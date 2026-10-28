"""The signed device list (ADR-007 Part 2).

A trusted device signs the full list of the account's approved devices with
the account signing key (Ed25519). The server checks and stores it, but trust
is decided on the devices: they verify the signature themselves and refuse an
older version than they have seen, so the server cannot silently add, hide or
re-add a device.

Signed bytes: b"tijori-device-list-v1\\n" + payload (UTF-8), where payload is
the JSON the device built:
    {"v": 1, "user": "<user id>", "version": <n>,
     "devices": [{"id": "<device id>", "key": "<device public key, base64>"}, ...]}
"""
from __future__ import annotations

import base64
import binascii
import json
from datetime import datetime, timezone

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import AccountCryptoProfile, DeviceKey, DeviceList, User

CONTEXT = b"tijori-device-list-v1\n"
MAX_PAYLOAD = 16 * 1024


def _bad(detail: str) -> HTTPException:
    return HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail=detail)


def current_list(db: Session, user_id: str) -> DeviceList | None:
    return db.get(DeviceList, user_id)


def store_signed_list(db: Session, user: User, payload: str, signature_b64: str) -> DeviceList:
    """Checks a new signed list and stores it. The caller commits."""
    profile = db.scalars(
        select(AccountCryptoProfile).where(AccountCryptoProfile.user_id == user.id)
    ).first()
    if profile is None or not profile.signing_public_key:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT,
                            detail="Set up the signing key first.")
    if len(payload) > MAX_PAYLOAD:
        raise _bad("device list too large")
    try:
        signature = base64.b64decode(signature_b64, validate=True)
        Ed25519PublicKey.from_public_bytes(profile.signing_public_key).verify(
            signature, CONTEXT + payload.encode("utf-8"))
    except (binascii.Error, ValueError, InvalidSignature):
        raise _bad("The device list's signature is not valid.") from None

    try:
        data = json.loads(payload)
        version = int(data["version"])
        entries = [(str(d["id"]), str(d["key"])) for d in data["devices"]]
    except (ValueError, KeyError, TypeError):
        raise _bad("device list is malformed") from None
    if data.get("v") != 1 or data.get("user") != user.id:
        raise _bad("device list is not for this account")

    existing = current_list(db, user.id)
    expected = (existing.version if existing else 0) + 1
    if version != expected:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT,
                            detail=f"Expected device list version {expected}.")
    for device_id, key_b64 in entries:
        device = db.get(DeviceKey, device_id)
        if (
            device is None
            or device.user_id != user.id
            or device.status != "active"
            or base64.b64encode(device.device_public_key).decode() != key_b64
        ):
            raise _bad("The device list names a device that isn't active on this account.")

    if existing is None:
        existing = DeviceList(user_id=user.id)
        db.add(existing)
    existing.version = version
    existing.payload = payload
    existing.signature = signature
    existing.updated_at = datetime.now(timezone.utc)
    return existing
