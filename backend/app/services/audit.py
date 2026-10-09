"""Tamper-evident, hash-chained audit log (design.md §15).

Order is defined by the chain itself (each event's prev_hash), not by
timestamps: clocks are coarse (e.g. ~15 ms on Windows), so several events can
share a timestamp and sorting by time would fork or misorder the chain.

Audit details must never contain plaintext user content or secrets — only
ids, categories, counts and outcomes.
"""
from __future__ import annotations

from datetime import datetime, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.crypto.envelope import audit_hash
from app.models import AuditEvent


def _tip(db: Session) -> AuditEvent | None:
    """The newest event: the only one no other event points back to."""
    referenced = select(AuditEvent.prev_hash)
    return db.scalars(select(AuditEvent).where(AuditEvent.hash.not_in(referenced))).first()


def record_event(db: Session, actor_user_id: str | None, event_type: str, detail: dict) -> AuditEvent:
    # NOTE: single-writer assumption. With concurrent workers on PostgreSQL,
    # take a transaction-level advisory lock here so two writers can't both
    # append to the same tip.
    prev = _tip(db)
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
    """Walk the chain from the genesis event; any tampering, fork or gap breaks it."""
    events = db.scalars(select(AuditEvent)).all()
    by_prev: dict[str, AuditEvent] = {}
    for ev in events:
        if ev.prev_hash in by_prev:
            return False  # fork: two events claim the same predecessor
        by_prev[ev.prev_hash] = ev

    prev_hash = ""
    walked = 0
    while prev_hash in by_prev:
        ev = by_prev[prev_hash]
        if ev.hash != audit_hash(prev_hash, ev.type, ev.detail, ev.at_iso):
            return False
        prev_hash = ev.hash
        walked += 1
    return walked == len(events)  # every event is reachable (nothing deleted)
