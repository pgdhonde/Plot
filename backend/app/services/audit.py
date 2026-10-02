"""Tamper-evident, hash-chained audit log (design.md §15)."""
from __future__ import annotations

from datetime import datetime, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.crypto.envelope import audit_hash
from app.models import AuditEvent


def record_event(db: Session, actor_user_id: str | None, event_type: str, detail: dict) -> AuditEvent:
    prev = db.scalars(select(AuditEvent).order_by(AuditEvent.at.desc())).first()
    prev_hash = prev.hash if prev else ""
    now = datetime.now(timezone.utc)
    at_iso = now.isoformat()
    h = audit_hash(prev_hash, event_type, detail, at_iso)
    event = AuditEvent(
        actor_user_id=actor_user_id,
        type=event_type,
        detail=detail,
        prev_hash=prev_hash,
        hash=h,
        at=now,
        # Store the exact canonical timestamp string that was hashed, so the
        # chain verifies regardless of DB tz-stripping on read.
        at_iso=at_iso,
    )
    db.add(event)
    db.commit()
    db.refresh(event)
    return event


def verify_chain(db: Session) -> bool:
    """Recompute the chain; any tampering breaks it."""
    events = db.scalars(select(AuditEvent).order_by(AuditEvent.at.asc())).all()
    prev_hash = ""
    for ev in events:
        expected = audit_hash(prev_hash, ev.type, ev.detail, ev.at_iso)
        if ev.prev_hash != prev_hash or ev.hash != expected:
            return False
        prev_hash = ev.hash
    return True
