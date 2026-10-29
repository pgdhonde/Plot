"""Trusted devices (ADR-007 Part 1): which device a sign-in belongs to, the
device limit, and removing a device."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from fastapi import HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.security import create_access_token, create_refresh_token
from app.models import DeviceKey, User
from app.schemas import TokenOut
from app.services.audit import record_event
from app.services.notifications import send_email
from app.services.push import notify_user

MAX_DEVICES = 5
LAST_SEEN_EVERY = timedelta(hours=1)
REMOVED = "revoked"  # the status value older code already uses


def _now() -> datetime:
    return datetime.now(timezone.utc)


WEB_SESSION = timedelta(hours=12)


def _aware(value: datetime) -> datetime:
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def active_device(db: Session, user_id: str, device_id: str | None) -> DeviceKey | None:
    """The user's own active device with this ID, or None. A temporary
    browser is removed once its 12-hour sign-in is over (ADR-008)."""
    if not device_id:
        return None
    device = db.get(DeviceKey, device_id)
    if device is None or device.user_id != user_id or device.status != "active":
        return None
    if (
        device.kind == "browser-temporary"
        and device.created_at is not None
        and _now() - _aware(device.created_at) >= WEB_SESSION
    ):
        device.status = REMOVED
        device.revoked_at = _now()
        device.wrapped_urk = b""
        device.wrapped_urk_nonce = b""
        db.commit()
        record_event(db, user_id, "device.temporary.expired", {"device_id": device.id})
        return None
    return device


def web_session_end() -> int:
    """When a web sign-in made now must end (Unix time)."""
    return int((_now() + WEB_SESSION).timestamp())


def tokens_for(
    user_id: str, device_id: str | None, session_end: int | None = None
) -> TokenOut:
    """Sign-in tokens, tied to the device when there is one: removing the
    device then stops them at once. [session_end] caps a web sign-in."""
    return TokenOut(
        access_token=create_access_token(
            user_id, device_id=device_id, session_end=session_end),
        refresh_token=create_refresh_token(
            user_id, device_id=device_id, session_end=session_end),
    )


def require_device_slot(db: Session, user_id: str) -> None:
    count = db.scalar(
        select(func.count()).select_from(DeviceKey).where(
            DeviceKey.user_id == user_id, DeviceKey.status == "active"
        )
    )
    if (count or 0) >= MAX_DEVICES:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail=f"You have {MAX_DEVICES} devices. Remove one first.",
        )


def touch(db: Session, device: DeviceKey) -> None:
    """Records when a device was last used, at most once an hour."""
    seen = device.last_seen_at
    if seen is not None and seen.tzinfo is None:
        seen = seen.replace(tzinfo=timezone.utc)
    if seen is None or _now() - seen >= LAST_SEEN_EVERY:
        device.last_seen_at = _now()
        db.commit()


def remove_device(db: Session, user: User, device: DeviceKey) -> None:
    """Marks the device removed (its tokens stop working), deletes its locked
    copy of the root key, and alerts the user."""
    device.status = REMOVED
    device.revoked_at = _now()
    device.wrapped_urk = b""
    device.wrapped_urk_nonce = b""
    db.commit()
    record_event(db, user.id, "device.removed",
                 {"device_id": device.id, "device_name": device.device_name})
    notify_user(db, user.id, "device_removed")
    try:
        send_email(
            user.email,
            "A device was removed from your Tijori account",
            f"\"{device.device_name or 'A device'}\" was removed from your Tijori "
            "account. It is signed out and its copy of your keys was deleted.\n\n"
            "If this wasn't you, sign in to Tijori now, change your password and "
            "check More → Your devices.",
        )
    except Exception:  # noqa: BLE001 — an alert problem must not undo removal
        record_event(db, user.id, "device.removed.alert_failed", {})
