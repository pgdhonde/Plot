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

from app.models import FamilyMember, Record, ShareGrant, User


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


def can_read_record(db: Session, user: User, record: Record) -> bool:
    # Family members can read records in their family.
    member = db.scalars(
        select(FamilyMember).where(
            FamilyMember.family_id == record.family_id, FamilyMember.user_id == user.id
        )
    ).first()
    if member:
        return True
    # Otherwise require an active, unexpired share grant to this user.
    grant = db.scalars(
        select(ShareGrant).where(
            ShareGrant.record_id == record.id,
            ShareGrant.recipient_user_id == user.id,
            ShareGrant.status == "active",
        )
    ).first()
    if grant and not _expired(grant.expires_at):
        return True
    return False


def can_write_record(db: Session, user: User, record: Record) -> bool:
    # Only family members with a writing role may mutate.
    member = db.scalars(
        select(FamilyMember).where(
            FamilyMember.family_id == record.family_id, FamilyMember.user_id == user.id
        )
    ).first()
    return bool(member and member.role in {"owner", "member"})


def readable_field_scope(db: Session, user: User, record: Record) -> set[str] | None:
    """Return None = all fields (family member); set = granted field keys only."""
    member = db.scalars(
        select(FamilyMember).where(
            FamilyMember.family_id == record.family_id, FamilyMember.user_id == user.id
        )
    ).first()
    if member:
        return None
    grant = db.scalars(
        select(ShareGrant).where(
            ShareGrant.record_id == record.id,
            ShareGrant.recipient_user_id == user.id,
            ShareGrant.status == "active",
        )
    ).first()
    if grant and not _expired(grant.expires_at):
        return set(grant.field_scope or [])
    return set()


def _expired(expires_at: str | None) -> bool:
    if not expires_at:
        return False
    try:
        return date.fromisoformat(expires_at) < date.today()
    except ValueError:
        return False
