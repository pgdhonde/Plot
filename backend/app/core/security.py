"""Password hashing and JWT helpers.

Note on zero-knowledge: the *account* password here protects login only.
It is NOT the user's data-encryption key. The data KEK/DEKs are derived and
held exclusively on the client device; the server stores only ciphertext,
public keys and wrapped (encrypted) private-key blobs it cannot open.
"""
from __future__ import annotations

import uuid
from datetime import datetime, timedelta, timezone
from typing import Any

import bcrypt
import jwt
from jwt import PyJWTError as JWTError

from app.core.config import get_settings

settings = get_settings()

# bcrypt operates on at most 72 bytes; truncate deterministically.
_BCRYPT_MAX = 72


def _prepare(password: str) -> bytes:
    return password.encode("utf-8")[:_BCRYPT_MAX]


def hash_password(password: str) -> str:
    return bcrypt.hashpw(_prepare(password), bcrypt.gensalt()).decode("utf-8")


def verify_password(password: str, hashed: str) -> bool:
    try:
        return bcrypt.checkpw(_prepare(password), hashed.encode("utf-8"))
    except ValueError:
        return False


def _create_token(sub: str, token_type: str, expires: timedelta, extra: dict | None = None) -> str:
    now = datetime.now(timezone.utc)
    payload: dict[str, Any] = {
        "sub": sub,
        "type": token_type,
        "iat": now,
        "exp": now + expires,
        "jti": uuid.uuid4().hex,
    }
    if extra:
        payload.update(extra)
    return jwt.encode(payload, settings.jwt_secret, algorithm=settings.jwt_algorithm)


def create_access_token(
    user_id: str,
    extra: dict | None = None,
    device_id: str | None = None,
    session_end: int | None = None,
) -> str:
    """[device_id] ties the token to a device (ADR-007): removing the device
    stops it at once. [session_end] (Unix time) ends a web sign-in for good
    (ADR-008): no token outlives it."""
    claims = dict(extra or {})
    if device_id:
        claims["did"] = device_id
    lifetime = timedelta(minutes=settings.access_token_minutes)
    if session_end is not None:
        claims["sx"] = session_end
        left = session_end - int(datetime.now(timezone.utc).timestamp())
        lifetime = min(lifetime, timedelta(seconds=max(left, 0)))
    return _create_token(user_id, "access", lifetime, claims)


def create_refresh_token(
    user_id: str, device_id: str | None = None, session_end: int | None = None
) -> str:
    claims: dict = {}
    if device_id:
        claims["did"] = device_id
    lifetime = timedelta(days=settings.refresh_token_days)
    if session_end is not None:
        claims["sx"] = session_end
        left = session_end - int(datetime.now(timezone.utc).timestamp())
        lifetime = min(lifetime, timedelta(seconds=max(left, 0)))
    return _create_token(user_id, "refresh", lifetime, claims or None)


def decode_token(token: str) -> dict:
    try:
        return jwt.decode(token, settings.jwt_secret, algorithms=[settings.jwt_algorithm])
    except JWTError as exc:  # pragma: no cover - exercised via API 401s
        raise ValueError("invalid token") from exc
