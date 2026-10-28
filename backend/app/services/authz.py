"""Server-side RBAC + ABAC (requirements R6/R7, design.md §2).

Deny-by-default. Family membership, ownership and roles are derived from
server state only; client-supplied family IDs / roles / ownership are never
trusted.
"""
from __future__ import annotations

from datetime import date

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import FamilyContact, FamilyMember, Record, ShareGrant, User


def require_membership(db: Session, user: User, family_id: str) -> FamilyMember:
    member = db.scalars(
        select(FamilyMember).where(
            FamilyMember.family_id == family_id, FamilyMember.user_id == user.id
        )
    ).first()
    if not member:
        # 404 to avoid confirming existence of a family the caller can't see.
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="not found")
    return member


def is_family_guest(db: Session, user: User, family_id: str) -> bool:
    """On a family's people list without being a member. A guest sees only
    the records that family shared with them; being listed grants nothing
    else."""
    return db.scalars(
        select(FamilyContact.id).where(
            FamilyContact.family_id == family_id,
            FamilyContact.email == user.email.strip().lower(),
        )
    ).first() is not None


def require_family_view(db: Session, user: User, family_id: str) -> None:
    """A member, or a guest (see is_family_guest). Callers must still filter
    to readable records."""
    if _membership(db, user, family_id) is None and not is_family_guest(db, user, family_id):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="not found")


def _membership(db: Session, user: User, family_id: str) -> FamilyMember | None:
    return db.scalars(
        select(FamilyMember).where(
            FamilyMember.family_id == family_id, FamilyMember.user_id == user.id
        )
    ).first()


def _active_grant(db: Session, user: User, record: Record) -> ShareGrant | None:
    grant = db.scalars(
        select(ShareGrant).where(
            ShareGrant.record_id == record.id,
            ShareGrant.recipient_user_id == user.id,
            ShareGrant.status == "active",
        )
    ).first()
    if grant is None or _expired(grant.expires_at):
        return None
    return grant


def owns_record(db: Session, user: User, record: Record) -> bool:
    """The record's owner, while still in its family, has full access.

    Belonging to the same family is not enough: other members see a record
    only when it is shared with them (model A — sharing grants access).
    """
    return record.owner_user_id == user.id and (
        _membership(db, user, record.family_id) is not None
    )


def can_read_record(db: Session, user: User, record: Record) -> bool:
    # The owner, or someone with an active, unexpired share grant.
    return owns_record(db, user, record) or _active_grant(db, user, record) is not None


def can_write_record(db: Session, user: User, record: Record) -> bool:
    # Only the owner, and only with a writing role in the family.
    if record.owner_user_id != user.id:
        return False
    member = _membership(db, user, record.family_id)
    return bool(member and member.role in {"owner", "member"})


def readable_field_scope(db: Session, user: User, record: Record) -> set[str] | None:
    """Return None = all fields (owner); set = granted field keys only."""
    if owns_record(db, user, record):
        return None
    grant = _active_grant(db, user, record)
    if grant is not None:
        return set(grant.field_scope or [])
    return set()


def readable_record_ids(db: Session, user: User, family_id: str):
    """SELECT of the ids of a family's records this user may read: their own
    plus those shared with them (active grants; expiry is checked by callers
    that need it, via can_read_record)."""
    shared = select(ShareGrant.record_id).where(
        ShareGrant.recipient_user_id == user.id, ShareGrant.status == "active"
    )
    return select(Record.id).where(
        Record.family_id == family_id,
        (Record.owner_user_id == user.id) | Record.id.in_(shared),
    )


def _expired(expires_at: str | None) -> bool:
    if not expires_at:
        return False
    try:
        return date.fromisoformat(expires_at) < date.today()
    except ValueError:
        return False
