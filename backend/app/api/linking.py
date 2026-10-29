"""Linking a device from a trusted one (ADR-007 Part 3).

1. The new device (signed in, no keys) makes its device key and ID and opens a
   link session; it shows a QR code (session + its key) and a typed code.
2. A trusted device scans the QR code (or looks the typed code up), and both
   screens show the same 6-digit number, computed on each device from the
   session, the new device's key and the account signing key. The server
   never sees the number; if it swapped a key, the numbers differ.
3. The trusted device approves: it uploads the root key sealed for the new
   device (envelope v2, bound to this session and device), which registers
   the device; it then signs it into the device list.
4. The new device collects the package once, with tokens tied to itself.

Sessions last 5 minutes, are approved once and collected once.
"""
from __future__ import annotations

import base64
import binascii
import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user, get_token_device_id, get_token_session_end
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import DeviceKey, LinkSession, User
from app.schemas import (
    LinkApproveIn,
    LinkApproveOut,
    LinkLookupOut,
    LinkPollOut,
    LinkStartIn,
    LinkStartOut,
)
from app.services.audit import record_event
from app.services.devices import active_device, require_device_slot, tokens_for
from app.services.notifications import send_email
from app.services.push import notify_user

router = APIRouter()

SESSION_TTL = timedelta(minutes=5)
CODE_ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
CODE_LENGTH = 8


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(value: datetime) -> datetime:
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def _normalize(code: str) -> str:
    c = code.upper().replace("-", "").replace(" ", "")
    return c.replace("I", "1").replace("L", "1").replace("O", "0")


def _code_hash(code: str) -> str:
    return hmac.new(get_settings().jwt_secret.encode(),
                    f"link-code:{_normalize(code)}".encode(), hashlib.sha256).hexdigest()


def _session(db: Session, user: User, session_id: str) -> LinkSession:
    s = db.get(LinkSession, session_id)
    if s is None or s.user_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="not found")
    if s.status == "pending" and _aware(s.expires_at) < _now():
        s.status = "expired"
        db.commit()
    return s


@router.post("/devices/link-sessions", response_model=LinkStartOut, status_code=201)
def start_link(
    body: LinkStartIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> LinkStartOut:
    """The new device asks to be linked."""
    limiter.hit(f"link-start:{user.id}", 5, window_seconds=3600)
    try:
        key = base64.b64decode(body.device_public_key, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail="device key must be base64") from None
    if len(key) != 32:
        raise HTTPException(status_code=422, detail="device key must be 32 bytes")
    if db.get(DeviceKey, body.device_id) is not None:
        raise HTTPException(status_code=409, detail="A device with this ID already exists.")
    raw = "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LENGTH))
    s = LinkSession(
        user_id=user.id,
        device_id=body.device_id,
        device_name=body.device_name,
        device_public_key=key,
        device_kind=body.device_kind,
        code_hash=_code_hash(raw),
        expires_at=_now() + SESSION_TTL,
    )
    db.add(s)
    db.commit()
    record_event(db, user.id, "device.link.started", {"session_id": s.id})
    return LinkStartOut(session_id=s.id, code=f"{raw[:4]}-{raw[4:]}",
                        expires_at=_aware(s.expires_at))


@router.get("/devices/link-sessions/lookup", response_model=LinkLookupOut)
def lookup_link(
    code: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> LinkLookupOut:
    """The trusted device types the code instead of scanning: only this
    account's own pending sessions are found."""
    limiter.hit(f"link-lookup:{user.id}", 10, window_seconds=3600)
    s = db.scalars(
        select(LinkSession).where(
            LinkSession.user_id == user.id,
            LinkSession.code_hash == _code_hash(code),
            LinkSession.status == "pending",
        )
    ).first()
    if s is None or _aware(s.expires_at) < _now():
        raise HTTPException(status_code=404, detail="That code isn't valid or has expired.")
    return LinkLookupOut(
        session_id=s.id, device_id=s.device_id, device_name=s.device_name,
        device_public_key=base64.b64encode(s.device_public_key).decode(),
    )


@router.post("/devices/link-sessions/{session_id}/approve", response_model=LinkApproveOut)
def approve_link(
    session_id: str,
    body: LinkApproveIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    approver_id: str | None = Depends(get_token_device_id),
) -> LinkApproveOut:
    """A trusted device approves: registers the new device with the root key
    sealed for it. Only a device of this account can approve."""
    approver = active_device(db, user.id, approver_id)
    if approver is None:
        raise HTTPException(status_code=403,
                            detail="Approve from a phone that already opens your details.")
    s = _session(db, user, session_id)
    if s.status != "pending":
        raise HTTPException(status_code=409, detail="This link has expired or was used.")
    require_device_slot(db, user.id)
    device = DeviceKey(
        id=s.device_id,
        user_id=user.id,
        device_name=s.device_name,
        device_public_key=s.device_public_key,
        # The root key reaches the device in the sealed package below; the
        # device keeps its own locked copy (ADR-005 F3).
        wrapped_urk=b"",
        wrapped_urk_nonce=b"",
        wrap_alg="link-v1",
        kind=s.device_kind,
        status="active",
        last_seen_at=_now(),
    )
    db.add(device)
    s.status = "approved"
    s.sealed = body.sealed.model_dump()
    s.approved_by = approver.id
    db.commit()
    record_event(db, user.id, "device.linked",
                 {"device_id": device.id, "approved_by": approver.id})
    notify_user(db, user.id, "device_linked")
    try:
        send_email(
            user.email,
            "New device linked to your Tijori account",
            f"\"{device.device_name or 'A device'}\" was linked to your Tijori account "
            f"from \"{approver.device_name or 'your phone'}\".\n\nIf this wasn't you, "
            "remove it under More → Your devices and change your password.",
        )
    except Exception:  # noqa: BLE001 — an alert problem must not undo the link
        record_event(db, user.id, "device.linked.alert_failed", {})
    return LinkApproveOut(device_id=device.id)


@router.get("/devices/link-sessions/{session_id}", response_model=LinkPollOut)
def poll_link(
    session_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    session_end: int | None = Depends(get_token_session_end),
) -> LinkPollOut:
    """The new device waits for approval, then collects its package once."""
    s = _session(db, user, session_id)
    if s.status != "approved":
        return LinkPollOut(status=s.status)
    sealed, s.sealed, s.status = s.sealed, None, "collected"
    db.commit()
    # A browser keeps the end of the sign-in it was linked from (ADR-008).
    tokens = tokens_for(user.id, s.device_id, session_end)
    return LinkPollOut(status="approved", device_id=s.device_id, sealed=sealed,
                       access_token=tokens.access_token, refresh_token=tokens.refresh_token)
