"""Messages and rights requests to Tijori (ADR-017 slice 2).

Readable by Tijori's team by design (the app says so before sending). The
team handles them with the ``support-*`` commands in ``app.cli``; there is no
admin website. The Grievance Officer's email alert carries only the
reference and type, never the text, so content doesn't sit in a mailbox.

Retention: when an account is deleted, formal grievances and rights requests
are kept for ``support_retention_days`` (3 years) as a legal record, with the
account's email; everything else is deleted with the account.
"""
from __future__ import annotations

import logging
import secrets
from datetime import datetime, timedelta, timezone

from sqlalchemy import delete, func, select, update
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import PartnerReport, RightsRequest, SupportMessage, SupportThread
from app.services.audit import record_event
from app.services.notifications import DeliveryError, send_email
from app.services.push import notify_user

log = logging.getLogger("tijori.support")

# Unambiguous characters for references (no 0/O, 1/I/L).
_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
KIND_LABELS = {
    "general": "General question",
    "privacy": "Privacy concern",
    "grievance": "Formal grievance",
    "partner": "Problem with a firm",
}
RIGHT_LABELS = {
    "access": "Access",
    "correction": "Correction",
    "erasure": "Erasure",
    "nomination": "Nomination",
}
STATUSES = ("sent", "received", "responded", "resolved")


def now() -> datetime:
    return datetime.now(timezone.utc)


def enabled() -> bool:
    return (get_settings().support or "").strip().lower() == "on"


def _new_reference(db: Session, prefix: str, model) -> str:
    while True:
        ref = prefix + "".join(secrets.choice(_ALPHABET) for _ in range(6))
        if db.scalars(select(model.id).where(model.reference == ref)).first() is None:
            return ref


def alert_grievance_officer(what: str, reference: str, kind: str) -> None:
    """Email the Grievance Officer that something arrived. Reference and type
    only: the text is read with the support commands. Never fails the
    request: a missing or failed email is logged."""
    to = get_settings().grievance_email.strip()
    if not to:
        log.info("support: no TIJORI_GRIEVANCE_EMAIL; alert for %s not sent", reference)
        return
    try:
        send_email(
            to,
            f"Tijori: new {what} {reference}",
            f"A new {what} arrived in Tijori.\n\n"
            f"Reference: {reference}\nType: {kind}\n\n"
            f"Read it on the server with:\n  python -m app.cli support-show {reference}\n\n"
            "The text is not included in this email on purpose.",
        )
    except DeliveryError:
        log.warning("support: alert email for %s could not be sent", reference)


# =============================================================================
# Customer side
# =============================================================================


def threads_today(db: Session, user_id: str) -> int:
    since = now() - timedelta(days=1)
    return db.scalar(
        select(func.count()).select_from(SupportThread).where(
            SupportThread.user_id == user_id, SupportThread.created_at >= since
        )
    ) or 0


def rights_today(db: Session, user_id: str) -> int:
    since = now() - timedelta(days=1)
    return db.scalar(
        select(func.count()).select_from(RightsRequest).where(
            RightsRequest.user_id == user_id, RightsRequest.created_at >= since
        )
    ) or 0


def open_thread(
    db: Session, *, user_id: str, email: str, kind: str, subject: str, body: str,
    partner_id: str | None,
) -> SupportThread:
    t = SupportThread(
        reference=_new_reference(db, "MSG-", SupportThread),
        user_id=user_id,
        email=email,
        kind=kind,
        subject=subject.strip(),
        partner_id=partner_id,
    )
    db.add(t)
    db.flush()
    db.add(SupportMessage(thread_id=t.id, sender="customer", body=body.strip()))
    db.commit()
    record_event(db, user_id, "support.thread_opened",
                 {"reference": t.reference, "kind": kind})
    alert_grievance_officer("message", t.reference, KIND_LABELS[kind])
    return t


def customer_reply(db: Session, t: SupportThread, body: str) -> None:
    db.add(SupportMessage(thread_id=t.id, sender="customer", body=body.strip()))
    t.status = "sent"
    t.updated_at = now()
    db.commit()
    record_event(db, t.user_id, "support.customer_replied", {"reference": t.reference})
    alert_grievance_officer("reply", t.reference, KIND_LABELS.get(t.kind, t.kind))


def open_rights_request(
    db: Session, *, user_id: str, email: str, right: str, details: str
) -> RightsRequest:
    r = RightsRequest(
        reference=_new_reference(db, "DP-", RightsRequest),
        user_id=user_id,
        email=email,
        right=right,
        details=details.strip(),
    )
    db.add(r)
    db.commit()
    record_event(db, user_id, "rights.requested", {"reference": r.reference, "right": right})
    alert_grievance_officer("rights request", r.reference, RIGHT_LABELS[right])
    return r


# =============================================================================
# Tijori team side (app.cli support-*)
# =============================================================================


def find(db: Session, reference: str) -> SupportThread | RightsRequest | None:
    ref = reference.strip().upper()
    model = RightsRequest if ref.startswith("DP-") else SupportThread
    return db.scalars(select(model).where(model.reference == ref)).first()


def open_items(db: Session) -> list[SupportThread | RightsRequest]:
    threads = db.scalars(
        select(SupportThread).where(SupportThread.status != "resolved")
        .order_by(SupportThread.created_at)
    ).all()
    rights = db.scalars(
        select(RightsRequest).where(RightsRequest.status != "resolved")
        .order_by(RightsRequest.created_at)
    ).all()
    return [*threads, *rights]


def mark_received(db: Session, item: SupportThread | RightsRequest) -> None:
    """Opening an item that was just sent acknowledges it."""
    if item.status == "sent":
        item.status = "received"
        item.updated_at = now()
        db.commit()
        record_event(db, None, "support.received", {"reference": item.reference})


def staff_reply(db: Session, item: SupportThread | RightsRequest, text: str) -> None:
    if isinstance(item, SupportThread):
        db.add(SupportMessage(thread_id=item.id, sender="tijori", body=text.strip()))
    else:
        item.response = (item.response + "\n\n" if item.response else "") + text.strip()
    item.status = "responded"
    item.updated_at = now()
    db.commit()
    record_event(db, None, "support.responded", {"reference": item.reference})
    if item.user_id:
        notify_user(db, item.user_id, "support_reply")


def close(db: Session, item: SupportThread | RightsRequest) -> None:
    item.status = "resolved"
    item.updated_at = now()
    db.commit()
    record_event(db, None, "support.resolved", {"reference": item.reference})
    if item.user_id:
        notify_user(db, item.user_id, "support_reply")


# =============================================================================
# Account deletion and retention
# =============================================================================


def on_account_deleted(db: Session, user_id: str) -> None:
    """Keep formal grievances and rights requests as a legal record (account
    id cleared, email kept, deleted after the retention period); delete
    other messages and the account's firm reports. Does not commit."""
    # Plain statements, run at once, so nothing points at the account when it
    # is deleted later in the same transaction.
    keep_until = now() + timedelta(days=get_settings().support_retention_days)
    others = select(SupportThread.id).where(
        SupportThread.user_id == user_id, SupportThread.kind != "grievance"
    )
    db.execute(delete(SupportMessage).where(SupportMessage.thread_id.in_(others)))
    db.execute(
        delete(SupportThread).where(
            SupportThread.user_id == user_id, SupportThread.kind != "grievance"
        )
    )
    db.execute(
        update(SupportThread).where(SupportThread.user_id == user_id)
        .values(user_id=None, retain_until=keep_until)
    )
    db.execute(
        update(RightsRequest).where(RightsRequest.user_id == user_id)
        .values(user_id=None, retain_until=keep_until)
    )
    db.execute(delete(PartnerReport).where(PartnerReport.user_id == user_id))


def purge_retained(db: Session, at: datetime | None = None) -> int:
    """Delete kept records whose retention period is over. Commits."""
    at = at or now()
    threads = db.scalars(
        select(SupportThread).where(
            SupportThread.retain_until.is_not(None), SupportThread.retain_until < at
        )
    ).all()
    for t in threads:
        db.execute(delete(SupportMessage).where(SupportMessage.thread_id == t.id))
        db.delete(t)
    rights = db.scalars(
        select(RightsRequest).where(
            RightsRequest.retain_until.is_not(None), RightsRequest.retain_until < at
        )
    ).all()
    for r in rights:
        db.delete(r)
    removed = len(threads) + len(rights)
    if removed:
        db.commit()
        record_event(db, None, "support.purged", {"items": removed})
    return removed
