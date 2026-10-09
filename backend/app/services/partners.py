"""Partner API keys and Tijori IDs.

Partner keys look like `tpk_<prefix>_<secret>`. Only the prefix (for lookup)
and SHA-256 of the 256-bit secret are stored; a fast hash is appropriate here
because the secret is random, not a human password.
"""
from __future__ import annotations

import hashlib
import hmac
import secrets

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Partner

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
    if partner.status != "active":
        return None, prefix
    return partner, prefix
