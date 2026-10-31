"""Shared API dependencies."""
from __future__ import annotations

import time

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.core.db import get_db
from app.core.security import decode_token, issued_before
from app.models import User
from app.services.devices import active_device, touch

# The app signs out and deletes its keys when it sees this (ADR-007).
DEVICE_REMOVED = "This device was removed from your account."
# A web sign-in is over after 12 hours (ADR-008).
WEB_SESSION_OVER = "Your web sign-in has ended. Please sign in again."
# A password reset signs out every other device.
PASSWORD_CHANGED = "Your password was changed. Please sign in again."  # noqa: S105 - a message

bearer = HTTPBearer(auto_error=False)


def get_current_user(
    creds: HTTPAuthorizationCredentials | None = Depends(bearer),
    db: Session = Depends(get_db),
) -> User:
    if creds is None:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="missing token")
    try:
        payload = decode_token(creds.credentials)
    except ValueError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED, detail="invalid token"
        ) from None
    if payload.get("type") != "access":
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="wrong token type")
    if payload.get("sx") is not None and time.time() >= payload["sx"]:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=WEB_SESSION_OVER)
    user = db.get(User, payload.get("sub"))
    if user is None or user.status != "active":
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="user not found")
    if issued_before(payload, user.password_changed_at):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=PASSWORD_CHANGED)
    # Tokens tied to a device stop as soon as that device is removed
    # (ADR-007). Older tokens without a device keep working until they expire.
    if payload.get("did") is not None:
        device = active_device(db, user.id, payload["did"])
        if device is None:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED, detail=DEVICE_REMOVED
            )
        touch(db, device)
    return user


def get_token_session_end(
    creds: HTTPAuthorizationCredentials | None = Depends(bearer),
) -> int | None:
    """When the current web sign-in ends (ADR-008), if it is one."""
    if creds is None:
        return None
    try:
        return decode_token(creds.credentials).get("sx")
    except ValueError:
        return None


def get_token_device_id(
    creds: HTTPAuthorizationCredentials | None = Depends(bearer),
) -> str | None:
    """The device the current token belongs to, if any."""
    if creds is None:
        return None
    try:
        return decode_token(creds.credentials).get("did")
    except ValueError:
        return None
