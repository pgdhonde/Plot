"""Cancelling a Google Play subscription when the account is deleted
(ADR-018 decision 11).

The server keeps only fingerprints of purchase tokens, so the Android app
sends its current tokens with the delete request. A token is cancelled only
if its fingerprint matches a purchase recorded for this account, Google
returns this account's code for it, and it still renews. Anything else is
ignored, so this can't cancel someone else's subscription.

Tokens live in memory for the request only: never stored, logged, put in an
error message or audited. Cancel only, never revoke or refund.

Behind TIJORI_PLAY_CANCEL_ON_DELETE ("off" | "on"; anything else is off).
"""
from __future__ import annotations

import logging
from dataclasses import dataclass, field

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import PlayPurchase, User
from app.services import google_play, plans

log = logging.getLogger("tijori.play_cancel")

MAX_TOKENS = 5
_MIN_TOKEN, _MAX_TOKEN = 10, 4096
# Google's states after which nothing more is charged.
_ENDED = {
    "SUBSCRIPTION_STATE_EXPIRED",
    "SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED",
}


def enabled() -> bool:
    return get_settings().play_cancel_on_delete.strip().lower() == "on"


def valid_tokens(tokens: list[str]) -> bool:
    return len(tokens) <= MAX_TOKENS and all(
        _MIN_TOKEN <= len(t) <= _MAX_TOKEN for t in tokens)


@dataclass
class CancelResult:
    # Internal purchase ids (never tokens).
    cancelled: list[str] = field(default_factory=list)
    failed: list[str] = field(default_factory=list)
    ignored: int = 0


def _renews(sub: dict) -> bool:
    line = (sub.get("lineItems") or [{}])[0]
    auto = bool((line.get("autoRenewingPlan") or {}).get("autoRenewEnabled", False))
    return auto and sub.get("subscriptionState") not in _ENDED


def cancel_for_deletion(db: Session, user: User, tokens: list[str]) -> CancelResult:
    """Cancel each of [user]'s renewing Play subscriptions among [tokens].
    Stops at nothing: every token is tried, and the caller deletes the
    account only if nothing failed."""
    out = CancelResult()
    account = plans.play_account_id(user)
    for token in dict.fromkeys(tokens):  # each once, in order
        row = db.scalars(select(PlayPurchase).where(
            PlayPurchase.token_hash == plans.token_hash(token),
            PlayPurchase.user_id == user.id,
        )).first()
        if row is None:
            out.ignored += 1
            continue
        try:
            sub = google_play.client.get_subscription(token)
        except google_play.PlayError:
            log.warning("Play cancel at deletion: Google couldn't be asked (purchase %s)", row.id)
            out.failed.append(row.id)
            continue
        owner = (sub.get("externalAccountIdentifiers") or {}).get("obfuscatedExternalAccountId")
        line = (sub.get("lineItems") or [{}])[0]
        product = line.get("productId")
        if owner != account or product not in google_play.PRODUCTS:
            out.ignored += 1
            continue
        if not _renews(sub):
            continue  # nothing will be charged
        try:
            google_play.client.cancel(product, token)
        except google_play.PlayError:
            log.warning("Play cancel at deletion failed (purchase %s)", row.id)
            out.failed.append(row.id)
            continue
        row.auto_renewing = False
        out.cancelled.append(row.id)
    db.flush()
    return out
