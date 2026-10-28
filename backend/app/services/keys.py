"""The one trusted public key per user (ADR-005 F1).

A user's encryption key is fixed once, by `/crypto/setup`, which records it in
their `AccountCryptoProfile` and cannot be run again. Every place that needs
"the user's key" — to share with them, assign them a task, wrap an item key
for them — must use this module, so that **no other key row is ever trusted**,
however new it is. Before this, the newest active `UserKey` won, so anyone
holding a login token could register their own key (via the retired
`POST /keys`) and receive what was shared with the user afterwards.
"""
from __future__ import annotations

from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import AccountCryptoProfile, UserKey


def trusted_key(db: Session, user_id: str) -> UserKey | None:
    """The active key matching the user's one-time crypto profile, or None
    if the user has not set up encryption."""
    profile_key = db.scalars(
        select(AccountCryptoProfile.public_key).where(
            AccountCryptoProfile.user_id == user_id
        )
    ).first()
    if profile_key is None:
        return None
    return db.scalars(
        select(UserKey)
        .where(
            UserKey.user_id == user_id,
            UserKey.active,
            UserKey.public_key == profile_key,
        )
        .order_by(UserKey.created_at)
    ).first()


def require_trusted_key(db: Session, user_id: str) -> UserKey:
    """Like `trusted_key`, but refuses when there is none."""
    key = trusted_key(db, user_id)
    if key is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Set up encryption on your device first.",
        )
    return key
