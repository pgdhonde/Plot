"""Stream files (ADR-023): removing their chunks, and the daily upkeep.

Every way a file row or an upload session goes away calls in here in the
same transaction, so its chunks are always queued for removal
(stored_file_deletions). The queue is emptied straight after the commit
where that is easy, and by the daily job ("file-upkeep") in any case.
"""
from __future__ import annotations

import logging
from collections.abc import Iterable
from datetime import datetime, timezone

from sqlalchemy import delete, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session
from sqlalchemy.sql import Select

from app.core.config import get_settings
from app.models import (
    DeliveryAttachment,
    PartnerShareFile,
    PartnerShareFileChunk,
    RecordAttachment,
    StoredFileDeletion,
    UploadSession,
    UploadSessionChunk,
)
from app.services.file_store import get_store

log = logging.getLogger(__name__)


def enabled() -> bool:
    return (get_settings().stream_files or "").strip().lower() == "on"


def allowed_categories() -> set[str]:
    raw = get_settings().stream_file_categories or ""
    return {c.strip() for c in raw.split(",") if c.strip()}


def category_allowed(category: str) -> bool:
    """Whether records in [category] may get stream files: listed, or every
    category when the setting is "all"."""
    allowed = allowed_categories()
    return "all" in allowed or category in allowed


def max_file_bytes() -> int:
    return get_settings().max_file_mb * 1024 * 1024


def _queue(db: Session, keys: Iterable[str | None]) -> None:
    rows = [{"storage_key": k, "created_at": datetime.now(timezone.utc)} for k in keys if k]
    if rows:
        db.execute(insert(StoredFileDeletion).values(rows).on_conflict_do_nothing())


def queue_keys(db: Session, keys: Iterable[str | None]) -> None:
    """Queue these storage keys' chunks for removal (same transaction)."""
    _queue(db, keys)


def queue_attachment_chunks(db: Session, attachment_ids: Iterable[str] | Select) -> None:
    """Call before deleting these file rows."""
    _queue(db, db.scalars(
        select(RecordAttachment.storage_key).where(
            RecordAttachment.id.in_(attachment_ids),
            RecordAttachment.storage_key.is_not(None),
        )
    ))


def delete_share_files(db: Session, share_ids: Iterable[str] | Select) -> None:
    """Delete the files of these partner shares, queueing the chunks of any
    sent in chunks (ADR-023 Addendum A). Does not commit."""
    file_ids = select(PartnerShareFile.id).where(PartnerShareFile.share_id.in_(share_ids))
    _queue(db, db.scalars(
        select(PartnerShareFile.storage_key).where(
            PartnerShareFile.share_id.in_(share_ids),
            PartnerShareFile.storage_key.is_not(None),
        )
    ))
    db.execute(delete(PartnerShareFileChunk).where(PartnerShareFileChunk.file_id.in_(file_ids)))
    db.execute(delete(PartnerShareFile).where(PartnerShareFile.share_id.in_(share_ids)))


def drop_sessions(db: Session, session_ids: Iterable[str] | Select) -> None:
    """Delete upload sessions and queue whatever chunks they received."""
    sessions = db.scalars(select(UploadSession).where(UploadSession.id.in_(session_ids))).all()
    if not sessions:
        return
    ids = [s.id for s in sessions]
    _queue(db, [s.storage_key for s in sessions])
    db.execute(delete(UploadSessionChunk).where(UploadSessionChunk.session_id.in_(ids)))
    db.execute(delete(UploadSession).where(UploadSession.id.in_(ids)))


def drop_sessions_for_records(db: Session, record_ids: Iterable[str] | Select) -> None:
    drop_sessions(db, select(UploadSession.id).where(UploadSession.record_id.in_(record_ids)))


def drop_sessions_for_user(db: Session, user_id: str) -> None:
    drop_sessions(db, select(UploadSession.id).where(UploadSession.user_id == user_id))


def remove_queued(db: Session, limit: int = 500) -> int:
    """Remove queued chunks from the store. Commits after each file."""
    store = get_store()
    removed = 0
    for row in db.scalars(select(StoredFileDeletion).limit(limit)).all():
        try:
            store.delete_all(db, row.storage_key)
        except Exception:  # noqa: BLE001 - kept queued; the next run retries
            log.exception("could not remove stored chunks")
            db.rollback()
            continue
        db.delete(row)
        db.commit()
        removed += 1
    return removed


def run_upkeep(db: Session) -> dict[str, int]:
    """Daily: drop expired uploads, remove queued chunks, and remove chunks
    that no file or upload points at (left by a crash between steps)."""
    now = datetime.now(timezone.utc)
    expired = list(db.scalars(select(UploadSession.id).where(UploadSession.expires_at <= now)))
    drop_sessions(db, expired)
    db.commit()
    removed = remove_queued(db, limit=10_000)
    store = get_store()
    # Listed before reading the database: an upload that starts in between
    # then counts as known, never as an orphan.
    stored = store.keys(db)
    known = set(db.scalars(
        select(RecordAttachment.storage_key).where(RecordAttachment.storage_key.is_not(None))
    )) | set(db.scalars(select(UploadSession.storage_key))) | set(db.scalars(
        select(PartnerShareFile.storage_key).where(PartnerShareFile.storage_key.is_not(None))
    )) | set(db.scalars(
        # ADR-023 Addendum B: files firms are sending, or sent, in chunks.
        select(DeliveryAttachment.storage_key).where(DeliveryAttachment.storage_key.is_not(None))
    ))
    orphans = 0
    for key in stored - known:
        store.delete_all(db, key)
        orphans += 1
    db.commit()
    return {"expired": len(expired), "removed": removed, "orphans": orphans}
