"""Partner API keys and Tijori IDs.

Partner keys look like `tpk_<prefix>_<secret>`. Only the prefix (for lookup)
and SHA-256 of the 256-bit secret are stored; a fast hash is appropriate here
because the secret is random, not a human password.
"""
from __future__ import annotations

import hashlib
import hmac
import secrets

from datetime import datetime, timezone

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import AccountCryptoProfile, Partner, TijoriHandle

# Crockford base32 without I, L, O, U to avoid transcription mistakes.
_HANDLE_ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
_HANDLE_LEN = 10  # 50 bits: not guessable at partner rate limits


def new_tijori_id() -> str:
    body = "".join(secrets.choice(_HANDLE_ALPHABET) for _ in range(_HANDLE_LEN))
    return f"TJ{body}"


def normalize_tijori_id(value: str) -> str:
    """Accept `TJ-ABCDE-12345`, `tj abcde 12345`, etc."""
    return "".join(ch for ch in value.upper() if ch.isalnum())


def format_tijori_id(handle: str) -> str:
    return f"{handle[:2]}-{handle[2:7]}-{handle[7:]}"


# ---------------------------------------------------------------- Tijori IDs
# ADR-022: every user with encryption set up has exactly one permanent ID.
# Users can only pause it; only Tijori support replaces it.


def current_tijori_id(db: Session, user_id: str) -> TijoriHandle | None:
    return db.scalars(
        select(TijoriHandle)
        .where(TijoriHandle.user_id == user_id, TijoriHandle.active)
        .order_by(TijoriHandle.created_at)
    ).first()


def _unused_handle(db: Session) -> str:
    handle = new_tijori_id()
    while db.scalars(select(TijoriHandle).where(TijoriHandle.handle == handle)).first():
        handle = new_tijori_id()
    return handle


def ensure_tijori_id(db: Session, user_id: str) -> tuple[TijoriHandle, bool]:
    """The user's Tijori ID, created if missing. Returns (id, created).

    A user who switched their ID off before ADR-022 gets one that starts
    paused, so that choice is respected. Doesn't commit.
    """
    existing = current_tijori_id(db, user_id)
    if existing is not None:
        return existing, False
    had_one = db.scalars(
        select(TijoriHandle.id).where(TijoriHandle.user_id == user_id)
    ).first() is not None
    handle = TijoriHandle(user_id=user_id, handle=_unused_handle(db), paused=had_one)
    db.add(handle)
    db.flush()
    return handle, True


def replace_tijori_id(db: Session, user_id: str) -> TijoriHandle:
    """Support only (abuse cases): the old ID stops working at once. The
    pause setting carries over. Doesn't commit."""
    old = current_tijori_id(db, user_id)
    paused = old.paused if old else False
    for h in db.scalars(
        select(TijoriHandle).where(TijoriHandle.user_id == user_id, TijoriHandle.active)
    ).all():
        h.active = False
        h.revoked_at = datetime.now(timezone.utc)
    handle = TijoriHandle(user_id=user_id, handle=_unused_handle(db), paused=paused)
    db.add(handle)
    db.flush()
    return handle


def backfill_tijori_ids(db: Session) -> tuple[int, int]:
    """Give every user with encryption set up a Tijori ID (ADR-022).
    Returns (created, created paused). Commits."""
    created = paused = 0
    for user_id in db.scalars(select(AccountCryptoProfile.user_id)).all():
        handle, new = ensure_tijori_id(db, user_id)
        if new:
            created += 1
            paused += handle.paused
    db.commit()
    return created, paused


def _hash_secret(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()


def create_partner(
    db: Session, name: str, kind: str, allowed_categories: list[str]
) -> tuple[Partner, str]:
    """Create a partner and return it with its API key (shown only once)."""
    prefix = secrets.token_hex(6)
    secret = secrets.token_urlsafe(32)
    partner = Partner(
        name=name,
        kind=kind,
        key_prefix=prefix,
        key_hash=_hash_secret(secret),
        allowed_categories=allowed_categories,
    )
    db.add(partner)
    db.commit()
    db.refresh(partner)
    return partner, f"tpk_{prefix}_{secret}"


def authenticate_partner(db: Session, api_key: str | None) -> tuple[Partner | None, str]:
    """Return (partner, prefix). Partner is None when the key is invalid."""
    if not api_key or not api_key.startswith("tpk_"):
        return None, ""
    parts = api_key.split("_", 2)
    if len(parts) != 3:
        return None, ""
    _, prefix, secret = parts
    partner = db.scalars(select(Partner).where(Partner.key_prefix == prefix)).first()
    # Hash even on a miss so timing doesn't reveal which prefixes exist.
    candidate = _hash_secret(secret)
    expected = partner.key_hash if partner else _hash_secret("")
    if partner is None or not hmac.compare_digest(candidate, expected):
        return None, prefix
    # A firm behind a portal never signs in with a key of its own
    # (ADR-017 slice 4); only the portal's key with the firm headers acts
    # for it.
    if partner.status != "active" or partner.parent_id is not None:
        return None, prefix
    return partner, prefix
