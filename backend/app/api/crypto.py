"""
Zero-knowledge cryptographic identity, device and recovery APIs.

The backend NEVER performs decryption and NEVER receives:
- User Root Key (URK)
- Recovery Key
- plaintext account private key
- plaintext device private keys
- plaintext DEKs

All encryption and key wrapping happens on the client.

Crypto V2:
- Account key: X25519
- Device key: X25519
- Account private key wrap: AES-256-GCM using random URK
- Device URK wrap: X25519 + HKDF-SHA256 + AES-256-GCM
- Recovery URK wrap: AES-256-GCM using independent Recovery Key

The legacy UserKey row is created temporarily so the existing
records/sharing implementation can continue using wrapped_deks.user_key_id.
It does NOT reintroduce password-derived encryption.
"""

from __future__ import annotations

import base64
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user, get_token_device_id, get_token_session_end
from app.core.security import verify_password
from app.core.ratelimit import limiter
from app.services.device_list import current_list, store_signed_list
from app.services.devices import (
    active_device,
    remove_device,
    require_device_slot,
    tokens_for,
)
from app.core.db import get_db
from app.models import (
    AccountCryptoProfile,
    DeviceKey,
    RecoveryPackage,
    User,
    UserKey,
)
from app.schemas import (
    CryptoProfileOut,
    CryptoSetupIn,
    CryptoSetupOut,
    DeviceEnrollIn,
    DeviceEnrollOut,
    DeviceListOut,
    DeviceOut,
    DeviceRemoveIn,
    SignedDeviceListIO,
    SigningKeyIn,
    RecoveryPackageOut,
)
from app.api.recovery import complete_recovery
from app.services.audit import record_event
from app.services.partners import ensure_tijori_id


router = APIRouter()


# -----------------------------------------------------------------------------
# Base64 helpers
# -----------------------------------------------------------------------------

def _b64d(value: str) -> bytes:
    """
    Decode validated base64 coming from the client.

    Cryptographic payloads are transferred as base64 strings over JSON
    but stored as binary in the database.
    """
    try:
        return base64.b64decode(value, validate=True)
    except Exception as exc:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail="invalid base64 cryptographic payload",
        ) from exc


def _b64e(value: bytes) -> str:
    """Encode database binary data for transport to the client."""
    return base64.b64encode(value).decode("ascii")


# -----------------------------------------------------------------------------
# Initial crypto setup
# -----------------------------------------------------------------------------

@router.post(
    "/crypto/setup",
    response_model=CryptoSetupOut,
    status_code=status.HTTP_201_CREATED,
)
def setup_crypto(
    body: CryptoSetupIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CryptoSetupOut:
    """
    Create the user's V2 zero-knowledge cryptographic identity.

    The client has already generated:
    - random User Root Key
    - account X25519 key pair
    - device X25519 key pair
    - independent Recovery Key

    The server receives only:
    - public keys
    - account private key encrypted by URK
    - URK wrapped for device
    - URK wrapped by Recovery Key

    The server never receives:
    - URK
    - Recovery Key
    - plaintext private keys
    """

    existing = db.scalars(
        select(AccountCryptoProfile).where(
            AccountCryptoProfile.user_id == user.id
        )
    ).first()

    if existing is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="crypto profile already exists",
        )

    # -------------------------------------------------------------------------
    # V2 account encryption identity
    # -------------------------------------------------------------------------

    profile = AccountCryptoProfile(
        user_id=user.id,
        version=body.crypto_version,
        key_alg="X25519",
        private_key_wrap_alg="AES-256-GCM",
        public_key=_b64d(
            body.account_public_key
        ),
        encrypted_private_key=_b64d(
            body.encrypted_account_private_key
        ),
        private_key_nonce=_b64d(
            body.private_key_nonce
        ),
    )

    # -------------------------------------------------------------------------
    # First trusted device
    # -------------------------------------------------------------------------

    device = DeviceKey(
        user_id=user.id,
        device_name=body.device_name,
        device_public_key=_b64d(
            body.device_public_key
        ),
        wrapped_urk=_b64d(
            body.device_wrapped_urk
        ),
        wrapped_urk_nonce=_b64d(
            body.device_wrapped_urk_nonce
        ),
        wrap_alg="X25519+HKDF-SHA256+AES-256-GCM",
        status="active",
    )
    if body.device_id is not None:
        # Made on the phone so it can sign the device list (ADR-007).
        if db.get(DeviceKey, body.device_id) is not None:
            raise HTTPException(status_code=409, detail="A device with this ID already exists.")
        device.id = body.device_id

    # -------------------------------------------------------------------------
    # Recovery package
    # -------------------------------------------------------------------------

    recovery = RecoveryPackage(
        user_id=user.id,
        wrapped_urk=_b64d(
            body.recovery_wrapped_urk
        ),
        nonce=_b64d(
            body.recovery_nonce
        ),
        wrap_alg="AES-256-GCM",
        version=1,
    )

    # -------------------------------------------------------------------------
    # Temporary V1/V2 compatibility bridge
    # -------------------------------------------------------------------------
    #
    # Existing records.py / sharing.py currently still depend on:
    #
    #     wrapped_deks.user_key_id -> user_keys.id
    #
    # Therefore we temporarily create a UserKey row representing the V2
    # account encryption key.
    #
    # IMPORTANT:
    #
    # This private-key blob is NOT protected by the login password.
    #
    # It is:
    #
    #     Account Private Key
    #          ↓
    #     AES-256-GCM
    #          ↓
    #     Random User Root Key
    #
    # kdf_salt is intentionally empty because V2 does not derive its
    # encryption key from the login password.
    #
    legacy_compatible_key = UserKey(
        user_id=user.id,
        version=2,
        alg="X25519+AES-256-GCM",
        public_key=_b64d(
            body.account_public_key
        ),
        wrapped_private_key=_b64d(
            body.encrypted_account_private_key
        ),
        kdf_salt=b"",
        kdf="URK-v2",
        active=True,
    )

    # -------------------------------------------------------------------------
    # Persist everything atomically
    # -------------------------------------------------------------------------

    db.add(profile)
    db.add(device)
    db.add(recovery)
    db.add(legacy_compatible_key)
    # Every account gets its permanent Tijori ID here (ADR-022). Only the
    # public key above is ever reachable through it; private keys never
    # leave the device unencrypted.
    ensure_tijori_id(db, user.id)

    try:
        db.commit()
    except Exception:
        db.rollback()
        raise

    db.refresh(profile)
    db.refresh(device)
    db.refresh(recovery)
    db.refresh(legacy_compatible_key)

    record_event(
        db,
        user.id,
        "crypto.setup",
        {
            "crypto_version": profile.version,
            "device_id": device.id,
            "account_key_version": legacy_compatible_key.version,
        },
    )

    tokens = tokens_for(user.id, device.id)
    return CryptoSetupOut(
        status="ok",
        device_id=device.id,
        crypto_version=profile.version,
        access_token=tokens.access_token,
        refresh_token=tokens.refresh_token,
    )


# -----------------------------------------------------------------------------
# Account crypto profile
# -----------------------------------------------------------------------------

@router.get(
    "/crypto/profile",
    response_model=CryptoProfileOut,
)
def get_crypto_profile(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CryptoProfileOut:
    """
    Return the user's encrypted account key package.

    The encrypted private key is safe to return because the server does not
    possess the User Root Key required to decrypt it.
    """

    profile = db.scalars(
        select(AccountCryptoProfile).where(
            AccountCryptoProfile.user_id == user.id
        )
    ).first()

    if profile is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="crypto profile not configured",
        )

    return CryptoProfileOut(
        account_public_key=_b64e(
            profile.public_key
        ),
        encrypted_account_private_key=_b64e(
            profile.encrypted_private_key
        ),
        private_key_nonce=_b64e(
            profile.private_key_nonce
        ),
        crypto_version=profile.version,
        key_alg=profile.key_alg,
        private_key_wrap_alg=profile.private_key_wrap_alg,
        signing_public_key=_b64e(profile.signing_public_key or b""),
        encrypted_signing_private_key=_b64e(profile.encrypted_signing_private_key or b""),
        signing_private_key_nonce=_b64e(profile.signing_private_key_nonce or b""),
    )


# -----------------------------------------------------------------------------
# Account signing key and the signed device list (ADR-007 Part 2)
# -----------------------------------------------------------------------------


@router.put("/crypto/signing-key", status_code=status.HTTP_204_NO_CONTENT,
            response_class=Response)
def set_signing_key(
    body: SigningKeyIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """Publishes the account's signing key, once. Like the account key, it
    can never be replaced: a new one would let whoever holds it vouch for
    devices."""
    profile = db.scalars(
        select(AccountCryptoProfile).where(AccountCryptoProfile.user_id == user.id)
    ).first()
    if profile is None:
        raise HTTPException(status_code=409, detail="Set up encryption on your device first.")
    if profile.signing_public_key:
        record_event(db, user.id, "signing_key.replace.rejected", {})
        raise HTTPException(status_code=409, detail="The signing key is already set.")
    public = _b64d(body.public_key)
    if len(public) != 32:
        raise HTTPException(status_code=422, detail="signing key must be 32 bytes")
    profile.signing_public_key = public
    profile.encrypted_signing_private_key = _b64d(body.encrypted_private_key)
    profile.signing_private_key_nonce = _b64d(body.nonce)
    db.commit()
    record_event(db, user.id, "signing_key.set", {})
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/devices/signed-list", response_model=SignedDeviceListIO)
def get_signed_device_list(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SignedDeviceListIO:
    row = current_list(db, user.id)
    if row is None:
        return SignedDeviceListIO()
    return SignedDeviceListIO(
        version=row.version, payload=row.payload, signature=_b64e(row.signature)
    )


@router.put("/devices/signed-list", response_model=SignedDeviceListIO)
def put_signed_device_list(
    body: SignedDeviceListIO,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SignedDeviceListIO:
    """Stores a device list signed on one of the user's devices: the next
    version, with a valid signature, naming only active devices."""
    limiter.hit(f"device-list:{user.id}", 30, window_seconds=3600)
    row = store_signed_list(db, user, body.payload, body.signature)
    db.commit()
    record_event(db, user.id, "device_list.signed", {"version": row.version})
    return SignedDeviceListIO(
        version=row.version, payload=row.payload, signature=_b64e(row.signature)
    )


# -----------------------------------------------------------------------------
# Recovery
# -----------------------------------------------------------------------------

@router.get(
    "/crypto/recovery",
    response_model=RecoveryPackageOut,
)
def get_recovery_package(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecoveryPackageOut:
    """
    Return the encrypted recovery package.

    The client must use the user's Recovery Key locally to decrypt this.

    The Recovery Key itself never exists on the server.
    """

    recovery = db.scalars(
        select(RecoveryPackage).where(
            RecoveryPackage.user_id == user.id
        )
    ).first()

    if recovery is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="recovery package not configured",
        )

    return RecoveryPackageOut(
        wrapped_urk=_b64e(
            recovery.wrapped_urk
        ),
        nonce=_b64e(
            recovery.nonce
        ),
        version=recovery.version,
        wrap_alg=recovery.wrap_alg,
    )


# -----------------------------------------------------------------------------
# Device management
# -----------------------------------------------------------------------------

@router.get(
    "/devices",
    response_model=DeviceListOut,
)
def list_devices(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    this_device: str | None = Depends(get_token_device_id),
) -> DeviceListOut:
    """
    Return devices registered to the current user.

    Only non-secret device information is returned.
    """

    devices = db.scalars(
        select(DeviceKey)
        .where(
            DeviceKey.user_id == user.id
        )
        .order_by(
            DeviceKey.created_at.desc()
        )
    ).all()

    return DeviceListOut(
        devices=[
            DeviceOut(
                id=device.id,
                device_name=device.device_name,
                device_public_key=_b64e(
                    device.device_public_key
                ),
                status=device.status,
                kind=device.kind,
                created_at=device.created_at,
                last_seen_at=device.last_seen_at,
                this_device=device.id == this_device,
            )
            for device in devices
        ]
    )

@router.post(
    "/devices/enroll",
    response_model=DeviceEnrollOut,
    status_code=status.HTTP_201_CREATED,
)
def enroll_device(
    body: DeviceEnrollIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    session_end: int | None = Depends(get_token_session_end),
) -> DeviceEnrollOut:
    """
    Register a new trusted device after client-side recovery.

    The client has already:
    - recovered the URK locally using the Recovery Key
    - generated a new device X25519 key pair
    - wrapped the URK for that device

    The backend receives only:
    - device public key
    - wrapped URK
    - nonce

    It never receives:
    - Recovery Key
    - plaintext URK
    - device private key
    - account private key
    """

    # Ensure the account actually has a V2 crypto identity.
    profile = db.scalars(
        select(AccountCryptoProfile).where(
            AccountCryptoProfile.user_id == user.id
        )
    ).first()

    if profile is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="crypto profile not configured",
        )

    # Recovery (ADR-006): enrolling with a recovery token uses up the backup
    # code and ends the recovery, in the same transaction as the new device.
    # A new device needs a backup-code recovery (ADR-006) or, later, a link
    # from a trusted device (ADR-007 Part 3); a signed-in session alone is
    # not enough.
    recovering = body.recovery_token is not None
    if not recovering:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Use a backup code or link this device from your phone.",
        )
    if body.lookup_id is None:
        raise HTTPException(status_code=422, detail="lookup_id is required")

    public_key = _b64d(
        body.device_public_key
    )

    # Prevent accidental duplicate active registration
    # of exactly the same device public key.
    existing = db.scalars(
        select(DeviceKey).where(
            DeviceKey.user_id == user.id,
            DeviceKey.device_public_key == public_key,
            DeviceKey.status == "active",
        )
    ).first()

    if existing is not None:
        complete_recovery(db, user, body.recovery_token, body.lookup_id)
        db.commit()
        record_event(db, user.id, "recovery.completed",
                     {"device_name": existing.device_name})
        tokens = tokens_for(user.id, existing.id)
        return DeviceEnrollOut(
            device_id=existing.id,
            status="already_enrolled",
            access_token=tokens.access_token,
            refresh_token=tokens.refresh_token,
        )

    require_device_slot(db, user.id)
    complete_recovery(db, user, body.recovery_token, body.lookup_id)

    device = DeviceKey(
        user_id=user.id,
        device_name=body.device_name,
        device_public_key=public_key,
        wrapped_urk=_b64d(
            body.wrapped_urk
        ),
        wrapped_urk_nonce=_b64d(
            body.wrapped_urk_nonce
        ),
        wrap_alg=(
            "X25519+HKDF-SHA256+AES-256-GCM"
        ),
        status="active",
        kind=body.device_kind,
        last_seen_at=datetime.now(
            timezone.utc
        ),
    )
    if body.device_id is not None:
        # Made on the phone so it can sign itself into the device list.
        if db.get(DeviceKey, body.device_id) is not None:
            raise HTTPException(status_code=409, detail="A device with this ID already exists.")
        device.id = body.device_id

    db.add(device)

    try:
        db.commit()
    except Exception:
        db.rollback()
        raise

    db.refresh(device)

    record_event(
        db,
        user.id,
        "device.enrolled",
        {
            "device_id": device.id,
            "device_name": device.device_name,
        },
    )
    # The user was alerted when the backup code was opened.
    record_event(db, user.id, "recovery.completed",
                 {"device_name": device.device_name})

    tokens = tokens_for(user.id, device.id, session_end)
    return DeviceEnrollOut(
        device_id=device.id,
        status="active",
        access_token=tokens.access_token,
        refresh_token=tokens.refresh_token,
    )

@router.post("/devices/{device_id}/remove")
def remove(
    device_id: str,
    body: DeviceRemoveIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    this_device: str | None = Depends(get_token_device_id),
) -> dict:
    """Remove a trusted device (ADR-007): it is signed out at once, its
    locked copy of the root key is deleted, and the user is alerted. Needs
    the password (ADR-009)."""
    limiter.hit(f"device-remove:{user.id}", 10, window_seconds=3600)
    if not verify_password(body.password, user.password_hash):
        record_event(db, user.id, "device.remove.bad_password", {"device_id": device_id})
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Wrong password.")
    device = db.get(DeviceKey, device_id)
    if device is None or device.user_id != user.id:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="device not found")
    if device.id == this_device:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="You can't remove the device you're using. Sign out instead.",
        )
    if device.status != "active":
        return {"status": "already_removed", "device_id": device.id}
    remove_device(db, user, device)
    return {"status": "removed", "device_id": device.id}


@router.post("/devices/{device_id}/trust")
def trust_browser(
    device_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    this_device: str | None = Depends(get_token_device_id),
) -> dict:
    """"Trust this browser": a temporary browser becomes a kept one. Only the
    browser itself can ask, from its own sign-in (ADR-008)."""
    device = active_device(db, user.id, device_id)
    if device is None or device.id != this_device:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="device not found")
    if device.kind != "browser-temporary":
        raise HTTPException(status_code=status.HTTP_409_CONFLICT,
                            detail="Only a temporary browser can be trusted.")
    device.kind = "browser"
    db.commit()
    record_event(db, user.id, "device.browser.trusted", {"device_id": device.id})
    return {"status": "trusted", "device_id": device.id}


@router.post("/devices/{device_id}/revoke", include_in_schema=False)
def revoke_device(device_id: str, user: User = Depends(get_current_user)) -> dict:
    """Retired: it marked a device without signing it out or deleting its
    copy of the keys. Use /devices/{id}/remove (ADR-007)."""
    raise HTTPException(
        status_code=status.HTTP_410_GONE,
        detail="Use /devices/{id}/remove.",
    )
