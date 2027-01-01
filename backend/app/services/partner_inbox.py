"""Partner deliveries waiting for the customer (ADR-017 slice 1).

A delivery the customer neither approves nor rejects is erased after
``delivery_ttl_days`` (30). One reminder push goes out
``delivery_reminder_days`` (5) before that. Erasing removes the sealed fields
and files; only the delivery's status row stays, so the partner can see it
expired.

``run_upkeep`` is run daily (``python -m app.cli partner-upkeep``). Expired
items are also erased when their customer opens the inbox, so nothing
expired is ever shown even if the daily run is late.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import PartnerDelivery
from app.services import delivery_files
from app.services.audit import record_event
from app.services.push import notify_user

# Statuses of a delivery the customer hasn't decided on yet.
WAITING = ("uploading", "pending")


def now() -> datetime:
    return datetime.now(timezone.utc)


def aware(value: datetime) -> datetime:
    # A datetime without a time zone is UTC (safety net).
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def erase(db: Session, delivery: PartnerDelivery, new_status: str) -> None:
    """Close [delivery] and erase its sealed content (fields and files).
    Does not commit."""
    delivery.status = new_status
    delivery.decided_at = now()
    delivery.fields = []
    delivery.for_person = None
    # Chunked files' chunks are queued for removal too (ADR-023 Addendum B).
    delivery_files.delete_files(db, [delivery.id])


def expire_due(db: Session, user_id: str | None = None, at: datetime | None = None) -> int:
    """Erase waiting deliveries past their expiry; only [user_id]'s when
    given. Returns how many. Commits."""
    at = at or now()
    q = select(PartnerDelivery).where(PartnerDelivery.status.in_(WAITING))
    if user_id is not None:
        q = q.where(PartnerDelivery.recipient_user_id == user_id)
    expired = [d for d in db.scalars(q).all() if aware(d.expires_at) < at]
    for d in expired:
        erase(db, d, "expired")
    if expired:
        db.commit()
        for d in expired:
            record_event(
                db, None, "partner.delivery_expired",
                {"delivery_id": d.id, "partner_id": d.partner_id,
                 "recipient_user_id": d.recipient_user_id},
            )
    return len(expired)


def send_expiry_reminders(db: Session, at: datetime | None = None) -> int:
    """One push per customer with deliveries that will be erased within the
    reminder period and weren't reminded about yet. Returns how many
    customers were reminded. Commits."""
    at = at or now()
    soon = at + timedelta(days=get_settings().delivery_reminder_days)
    due = [
        d for d in db.scalars(
            select(PartnerDelivery).where(
                PartnerDelivery.status == "pending",
                PartnerDelivery.reminded_at.is_(None),
            )
        ).all()
        if at <= aware(d.expires_at) <= soon
    ]
    for d in due:
        d.reminded_at = at
    db.commit()
    users = sorted({d.recipient_user_id for d in due})
    for user_id in users:
        notify_user(db, user_id, "delivery_expiring")
        record_event(
            db, None, "partner.delivery_reminder_sent",
            {"recipient_user_id": user_id,
             "count": sum(1 for d in due if d.recipient_user_id == user_id)},
        )
    return len(users)


def purge_history(db: Session, at: datetime | None = None) -> int:
    """Delete decided deliveries older than the history period (12 months,
    ADR-017 slice 2). Their content was already erased; this removes the
    metadata row. Returns how many. Commits."""
    at = at or now()
    cutoff = at - timedelta(days=get_settings().delivery_history_days)
    old = db.scalars(
        select(PartnerDelivery).where(
            PartnerDelivery.status.not_in(WAITING),
            PartnerDelivery.created_at < cutoff,
        )
    ).all()
    for d in old:
        delivery_files.delete_files(db, [d.id])
        db.delete(d)
    if old:
        db.commit()
        record_event(db, None, "partner.history_purged", {"deliveries": len(old)})
    return len(old)


def drop_stale_uploads(db: Session, at: datetime | None = None) -> int:
    """Chunked delivery files left unfinished for 24 hours (ADR-023
    Addendum B7). Commits."""
    dropped = delivery_files.drop_stale(db, at=at)
    if dropped:
        db.commit()
        record_event(db, None, "partner.delivery_uploads_dropped", {"files": dropped})
    return dropped


def run_upkeep(db: Session, at: datetime | None = None) -> dict[str, int]:
    at = at or now()
    from app.services import partner_shares, support  # noqa: PLC0415

    return {
        "delivery_uploads_dropped": drop_stale_uploads(db, at=at),
        "expired": expire_due(db, at=at),
        "reminded": send_expiry_reminders(db, at=at),
        "history_purged": purge_history(db, at=at),
        "support_purged": support.purge_retained(db, at=at),
        # ADR-017 slice 3: shares, unfinished uploads and requests.
        **{f"shares_{k}": v for k, v in partner_shares.run_upkeep(db, at=at).items()},
    }
