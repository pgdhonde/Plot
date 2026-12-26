"""Files in partner deliveries: limits and removal (ADR-017, ADR-023
Addendum B).

- Inbox limit: undecided deliveries one customer has waiting, all firms and
  all files together, at most ``delivery_inbox_mb``. Counted from the file
  rows, so space comes back as soon as a delivery is accepted, rejected,
  expires or a file is cancelled.
- Daily limit: what one firm starts uploading in a UTC day, at most
  ``partner_daily_mb`` (table partner_upload_days). Given back only when an
  unfinished chunked upload is cancelled or expires.
- Every way a delivery file goes away calls ``delete_files`` or
  ``drop_file`` in the same transaction, so chunks are always queued for
  removal from the file store.
"""
from __future__ import annotations

from collections.abc import Iterable
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException
from sqlalchemy import delete, func, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session
from sqlalchemy.sql import Select

from app.core.config import get_settings
from app.models import DeliveryAttachment, DeliveryFileChunk, PartnerDelivery, PartnerUploadDay
from app.services import stream_files

WHOLE_V1 = "whole-v1"
STREAM_V1 = "stream-v1"
MB = 1024 * 1024
# Deliveries the customer hasn't decided on (same as partner_inbox.WAITING).
_WAITING = ("uploading", "pending")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(t: datetime) -> datetime:
    return t if t.tzinfo else t.replace(tzinfo=timezone.utc)


def enabled() -> bool:
    """TIJORI_STREAM_DELIVERIES is on (ADR-023 Addendum B6)."""
    return (get_settings().stream_deliveries or "").strip().lower() == "on"


def files_received(db: Session, delivery_id: str) -> int:
    """Files fully arrived (a chunked one counts once every chunk has)."""
    return db.scalar(
        select(func.count()).select_from(DeliveryAttachment).where(
            DeliveryAttachment.delivery_id == delivery_id,
            DeliveryAttachment.complete.is_(True),
        )
    ) or 0


def files_started(db: Session, delivery_id: str) -> int:
    """Files in the delivery, finished or still arriving in chunks."""
    return db.scalar(
        select(func.count()).select_from(DeliveryAttachment)
        .where(DeliveryAttachment.delivery_id == delivery_id)
    ) or 0


# --- Inbox limit -------------------------------------------------------------


def inbox_bytes(db: Session, user_id: str) -> int:
    """Declared size of every file waiting for this customer, finished or
    not, from every firm."""
    return db.scalar(
        select(func.coalesce(func.sum(DeliveryAttachment.size_bytes), 0))
        .join(PartnerDelivery, PartnerDelivery.id == DeliveryAttachment.delivery_id)
        .where(PartnerDelivery.recipient_user_id == user_id,
               PartnerDelivery.status.in_(_WAITING))
    ) or 0


def check_inbox(db: Session, user_id: str, size_bytes: int) -> None:
    """Refuse a file that would take the customer's waiting deliveries over
    the inbox limit (409 inbox_full)."""
    cap = get_settings().delivery_inbox_mb * MB
    if inbox_bytes(db, user_id) + size_bytes > cap:
        raise HTTPException(status_code=409, detail="inbox_full")


# --- Daily limit per firm ----------------------------------------------------


def _day(t: datetime) -> str:
    return _aware(t).astimezone(timezone.utc).strftime("%Y-%m-%d")


def _seconds_to_next_day(at: datetime) -> int:
    at = _aware(at).astimezone(timezone.utc)
    tomorrow = (at + timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0)
    return max(1, int((tomorrow - at).total_seconds()))


def take_daily(db: Session, partner_id: str, size_bytes: int,
               at: datetime | None = None) -> None:
    """Count [size_bytes] against the firm's allowance for today, or refuse
    (429 daily_limit, Retry-After until the next UTC day). One conditional
    update, so two uploads at once can't both slip under the limit. Does
    not commit."""
    at = at or _now()
    day = _day(at)
    cap = get_settings().partner_daily_mb * MB
    db.execute(
        insert(PartnerUploadDay)
        .values(partner_id=partner_id, day=day, bytes_started=0)
        .on_conflict_do_nothing()
    )
    took = db.execute(
        update(PartnerUploadDay)
        .where(PartnerUploadDay.partner_id == partner_id,
               PartnerUploadDay.day == day,
               PartnerUploadDay.bytes_started + size_bytes <= cap)
        .values(bytes_started=PartnerUploadDay.bytes_started + size_bytes)
    ).rowcount
    if took != 1:
        raise HTTPException(status_code=429, detail="daily_limit",
                            headers={"Retry-After": str(_seconds_to_next_day(at))})


def give_back(db: Session, partner_id: str, started_at: datetime, size_bytes: int) -> None:
    """Return an unfinished upload's bytes to the day it was counted on.
    Does not commit."""
    db.execute(
        update(PartnerUploadDay)
        .where(PartnerUploadDay.partner_id == partner_id,
               PartnerUploadDay.day == _day(started_at))
        .values(bytes_started=func.greatest(PartnerUploadDay.bytes_started - size_bytes, 0))
    )


# --- Removal -----------------------------------------------------------------


def drop_file(db: Session, a: DeliveryAttachment, partner_id: str) -> None:
    """Remove one file (a cancelled or expired upload): its chunks are
    queued, and an unfinished one's bytes go back to the firm's day. Does
    not commit."""
    if not a.complete:
        give_back(db, partner_id, a.created_at, a.size_bytes)
    stream_files.queue_keys(db, [a.storage_key])
    db.execute(delete(DeliveryFileChunk).where(DeliveryFileChunk.file_id == a.id))
    db.delete(a)


def delete_files(db: Session, delivery_ids: Iterable[str] | Select) -> None:
    """Remove every file of these deliveries with their chunks. Unfinished
    uploads give their bytes back to the firm. Does not commit."""
    rows = db.execute(
        select(DeliveryAttachment, PartnerDelivery.partner_id)
        .join(PartnerDelivery, PartnerDelivery.id == DeliveryAttachment.delivery_id)
        .where(DeliveryAttachment.delivery_id.in_(delivery_ids))
    ).all()
    for a, partner_id in rows:
        if not a.complete:
            give_back(db, partner_id, a.created_at, a.size_bytes)
    stream_files.queue_keys(db, [a.storage_key for a, _ in rows])
    ids = [a.id for a, _ in rows]
    if ids:
        db.execute(delete(DeliveryFileChunk).where(DeliveryFileChunk.file_id.in_(ids)))
        db.execute(delete(DeliveryAttachment).where(DeliveryAttachment.id.in_(ids)))


def drop_stale(db: Session, at: datetime | None = None, delivery_id: str | None = None) -> int:
    """Remove chunked uploads left unfinished for longer than
    ``stream_upload_hours``; only [delivery_id]'s when given. The delivery
    stays, so the firm can send the file again. Returns how many. Does not
    commit."""
    at = at or _now()
    cutoff = at - timedelta(hours=get_settings().stream_upload_hours)
    q = (select(DeliveryAttachment, PartnerDelivery.partner_id)
         .join(PartnerDelivery, PartnerDelivery.id == DeliveryAttachment.delivery_id)
         .where(DeliveryAttachment.complete.is_(False)))
    if delivery_id is not None:
        q = q.where(DeliveryAttachment.delivery_id == delivery_id)
    stale = [(a, p) for a, p in db.execute(q).all() if _aware(a.created_at) <= cutoff]
    for a, partner_id in stale:
        drop_file(db, a, partner_id)
    return len(stale)
