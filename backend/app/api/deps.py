"""Shared API dependencies."""
from __future__ import annotations

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.core.db import get_db
from app.core.security import decode_token
from app.models import User
from app.services.devices import active_device, touch

# The app signs out and deletes its keys when it sees this (ADR-007).
DEVICE_REMOVED = "This device was removed from your account."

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
    user = db.get(User, payload.get("sub"))
    if user is None or user.status != "active":
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="user not found")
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
