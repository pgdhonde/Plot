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
        # Millisecond issue time: a password reset ends every token issued
        # before it, even within the same second.
        "iatms": int(now.timestamp() * 1000),
        "exp": now + expires,
        "jti": uuid.uuid4().hex,
    }
    if extra:
        payload.update(extra)
    return jwt.encode(payload, settings.jwt_secret, algorithm=settings.jwt_algorithm)


def create_signed_token(
    sub: str, token_type: str, expires: timedelta, claims: dict | None = None
) -> str:
    """A short-lived signed ticket of [token_type] (e.g. a password reset)."""
    return _create_token(sub, token_type, expires, claims)


def issued_before(payload: dict, moment: datetime | None) -> bool:
    """Was the token issued before [moment] (e.g. a password change)?"""
    if moment is None:
        return False
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    # Older tokens have whole seconds only: counted as issued at the end of
    # that second, so one from the same second as the change is refused.
    issued = payload.get("iatms")
    if issued is None:
        issued = int(payload.get("iat", 0)) * 1000 + 999
    return int(issued) <= int(moment.timestamp() * 1000)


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
    lifetime = _app_idle_cap(timedelta(minutes=settings.access_token_minutes), session_end)
    if session_end is not None:
        claims["sx"] = session_end
        left = session_end - int(datetime.now(timezone.utc).timestamp())
        lifetime = min(lifetime, timedelta(seconds=max(left, 0)))
    return _create_token(user_id, "access", lifetime, claims)


def _app_idle_cap(lifetime: timedelta, session_end: int | None) -> timedelta:
    """App sign-ins (no [session_end]; the web has one) last at most
    phone_idle_minutes. Every renewal starts that time again, so they end
    only after that long without contact with the server."""
    minutes = settings.phone_idle_minutes
    if session_end is not None or minutes <= 0:
        return lifetime
    return min(lifetime, timedelta(minutes=minutes))


def create_refresh_token(
    user_id: str, device_id: str | None = None, session_end: int | None = None
) -> str:
    claims: dict = {}
    if device_id:
        claims["did"] = device_id
    lifetime = _app_idle_cap(timedelta(days=settings.refresh_token_days), session_end)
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
