"""Wrapped file keys for share recipients (ADR-013).

Every way a recipient loses access to a record (unticking a file, stopping
the share, being removed from the family, the file or an account being
deleted) goes through here, so their wrapped copies are always removed.
"""
from __future__ import annotations

from collections.abc import Iterable

from sqlalchemy import delete, select
from sqlalchemy.orm import Session
from sqlalchemy.sql import Select

from app.models import AttachmentWrap, RecordAttachment


def drop_wraps_for_attachments(db: Session, attachment_ids: Iterable[str] | Select) -> None:
    """Delete every recipient's wrapped keys for these files."""
    db.execute(delete(AttachmentWrap).where(AttachmentWrap.attachment_id.in_(attachment_ids)))


def drop_record_wraps(db: Session, record_id: str, key_ids: Iterable[str] | Select) -> int:
    """Delete the wrapped keys these recipient keys hold for a record's files."""
    files = select(RecordAttachment.id).where(RecordAttachment.record_id == record_id)
    wraps = db.scalars(
        select(AttachmentWrap).where(
            AttachmentWrap.attachment_id.in_(files), AttachmentWrap.user_key_id.in_(key_ids)
        )
    ).all()
    for w in wraps:
        db.delete(w)
    return len(wraps)


def drop_wraps_for_keys(db: Session, key_ids: Iterable[str] | Select) -> None:
    """Delete every wrapped file key held by these recipient keys."""
    db.execute(delete(AttachmentWrap).where(AttachmentWrap.user_key_id.in_(key_ids)))
