"""App Store Server Notifications, version 2 (ADR-018 phase 5).

``handle`` applies one Apple-signed notification: it finds the subscription
the app already sent us, asks Apple for its current state, and sets the
plan. ``catch_up`` (daily, in ``plan-upkeep``) replays the notifications Apple
sent in the last two days, so one that never reached us can't leave a wrong
plan. It needs no stored transaction id: we keep only fingerprints.
"""
from __future__ import annotations

import logging
import time

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import ApplePurchase, User
from app.services import app_store, plans
from app.services.audit import record_event

log = logging.getLogger("tijori.apple")

CATCH_UP_HOURS = 48


def handle(db: Session, signed_payload: str) -> str:
    """Apply one signed notification. Returns what happened, for logs.
    Raises AppleRefused (not Apple's) or AppleError (try again later)."""
    note, env = app_store.client.notification(signed_payload)
    kind = note.rawNotificationType or "unknown"
    data = note.data
    if data is None or not data.signedTransactionInfo:
        return f"ignored:{kind}"  # e.g. TEST, or a summary
    tx = app_store.client.transaction_in(data.signedTransactionInfo, env)
    family = tx.inAppOwnershipType == app_store.InAppOwnershipType.FAMILY_SHARED
    key = app_store.purchase_key(tx.originalTransactionId or "", family, tx.appTransactionId)
    row = db.scalars(select(ApplePurchase).where(ApplePurchase.key_hash == key)).first()
    if row is None:
        # Not yet sent by the app; it will be when the app checks it.
        return f"unknown:{kind}"
    user = db.get(User, row.user_id)
    if user is None:
        return f"no_account:{kind}"
    if kind == "REVOKE" and tx.revocationDate:
        # A family share withdrawn: the plan ends at once, even if Apple no
        # longer reports the subscription to this member.
        sub = app_store.to_subscription(tx, None, "REVOKED", env)
    else:
        sub = app_store.client.subscription(tx, env)
    plans.record_apple_subscription(db, user, key, sub)
    db.commit()
    record_event(db, user.id, "plan.apple_notification", {
        "purchase_id": row.id, "state": row.state, "type": kind,
        "subtype": note.rawSubtype,
    })
    return f"applied:{kind}"


def catch_up(db: Session, *, now_ms: int | None = None) -> dict[str, int]:
    """Replay the last two days of Apple's notifications, in each environment
    the server can ask. Safe to repeat: each one re-applies Apple's state."""
    result = {"applied": 0, "skipped": 0, "failed": 0}
    if not app_store.enabled():
        return result
    end = now_ms or int(time.time() * 1000)
    start = end - CATCH_UP_HOURS * 3600 * 1000
    for env in (app_store.PRODUCTION, app_store.SANDBOX):
        try:
            payloads = app_store.client.api_notification_history(env, start, end)
        except app_store.AppleNotConfigured:
            return result
        except app_store.AppleError:
            log.warning("Apple notification history unavailable (%s)", env)
            result["failed"] += 1
            continue
        for signed in payloads:
            try:
                outcome = handle(db, signed)
            except (app_store.AppleRefused, app_store.AppleError):
                db.rollback()
                result["failed"] += 1
                continue
            result["applied" if outcome.startswith("applied") else "skipped"] += 1
    return result
