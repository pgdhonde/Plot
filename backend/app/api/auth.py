"""Authentication, MFA and device-key registration (R1, R3, R5)."""
from __future__ import annotations

import base64
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.config import get_settings
from app.core.db import get_db
from app.core.security import (
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    verify_password,
)
from app.models import User, UserKey
from app.schemas import (
    KeyRegisterIn,
    LoginIn,
    PublicKeyOut,
    RefreshIn,
    RegisterIn,
    TokenOut,
)
from app.services.audit import record_event

router = APIRouter()
settings = get_settings()


@router.post("/auth/register", response_model=TokenOut, status_code=201)
def register(body: RegisterIn, db: Session = Depends(get_db)) -> TokenOut:
    if db.scalars(select(User).where(User.email == body.email)).first():
        raise HTTPException(status_code=409, detail="email already registered")
    user = User(
        email=body.email,
        password_hash=hash_password(body.password),
        display_name=body.display_name,
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    record_event(db, user.id, "auth.register", {"email": body.email})
    return TokenOut(
        access_token=create_access_token(user.id),
        refresh_token=create_refresh_token(user.id),
    )


@router.post("/auth/login", response_model=TokenOut)
def login(body: LoginIn, db: Session = Depends(get_db)) -> TokenOut:
    user = db.scalars(select(User).where(User.email == body.email)).first()
    if user is None:
        raise HTTPException(status_code=401, detail="invalid credentials")

    now = datetime.now(timezone.utc)
    locked_until = user.locked_until
    if locked_until is not None and locked_until.tzinfo is None:
        locked_until = locked_until.replace(tzinfo=timezone.utc)
    if locked_until and locked_until > now:
        raise HTTPException(status_code=423, detail="account locked")

    if not verify_password(body.password, user.password_hash):
        user.failed_logins += 1
        if user.failed_logins >= settings.max_failed_logins:
            user.locked_until = now + timedelta(minutes=settings.lockout_minutes)
            record_event(db, user.id, "auth.lockout", {"email": user.email})
        db.commit()
        raise HTTPException(status_code=401, detail="invalid credentials")

    if user.mfa_enabled:
        if not body.totp:
            return TokenOut(access_token="", refresh_token="", mfa_required=True)
        if not _verify_totp(user.totp_secret, body.totp):
            raise HTTPException(status_code=401, detail="invalid mfa code")

    user.failed_logins = 0
    user.locked_until = None
    db.commit()
    record_event(db, user.id, "auth.login", {"email": user.email})
    return TokenOut(
        access_token=create_access_token(user.id),
        refresh_token=create_refresh_token(user.id),
    )


@router.post("/auth/token/refresh", response_model=TokenOut)
def refresh(body: RefreshIn, db: Session = Depends(get_db)) -> TokenOut:
    try:
        payload = decode_token(body.refresh_token)
    except ValueError:
        raise HTTPException(status_code=401, detail="invalid token")
    if payload.get("type") != "refresh":
        raise HTTPException(status_code=401, detail="wrong token type")
    user = db.get(User, payload.get("sub"))
    if user is None:
        raise HTTPException(status_code=401, detail="user not found")
    return TokenOut(
        access_token=create_access_token(user.id),
        refresh_token=create_refresh_token(user.id),  # rotation
    )


@router.post("/keys", status_code=201)
def register_key(
    body: KeyRegisterIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Store ONLY the public key, KDF salt and wrapped (opaque) private blob.

    The server never receives the plaintext private key, master secret or KEK.
    """
    # Deactivate older active keys of same version lineage (simple model).
    for k in db.scalars(select(UserKey).where(UserKey.user_id == user.id, UserKey.active)):
        if k.version == body.version:
            k.active = False
    key = UserKey(
        user_id=user.id,
        version=body.version,
        alg=body.alg,
        kdf=body.kdf,
        public_key=_b64d(body.public_key),
        wrapped_private_key=_b64d(body.wrapped_private_key),
        kdf_salt=_b64d(body.kdf_salt),
    )
    db.add(key)
    db.commit()
    db.refresh(key)
    record_event(db, user.id, "keys.register", {"key_id": key.id, "version": key.version})
    return {"id": key.id, "version": key.version}


@router.get("/auth/me")
def me(user: User = Depends(get_current_user)) -> dict:
    return {"id": user.id, "email": user.email, "display_name": user.display_name}


@router.get("/keys/{user_id}/public", response_model=PublicKeyOut)
def get_public_key(
    user_id: str,
    _: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> PublicKeyOut:
    key = db.scalars(
        select(UserKey).where(UserKey.user_id == user_id, UserKey.active).order_by(
            UserKey.version.desc()
        )
    ).first()
    if key is None:
        raise HTTPException(status_code=404, detail="no key")
    return PublicKeyOut(
        user_id=user_id, version=key.version, public_key=_b64e(key.public_key), alg=key.alg
    )


def _b64d(s: str) -> bytes:
    return base64.b64decode(s)


def _b64e(b: bytes) -> str:
    return base64.b64encode(b).decode()


def _verify_totp(secret: str | None, code: str) -> bool:
    if not secret:
        return False
    try:
        import pyotp

        return pyotp.TOTP(secret).verify(code, valid_window=1)
    except Exception:
        return False
