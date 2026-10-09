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

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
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
    RecoveryPackageOut,
)
from app.services.audit import record_event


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

    return CryptoSetupOut(
        status="ok",
        device_id=device.id,
        crypto_version=profile.version,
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
        return DeviceEnrollOut(
            device_id=existing.id,
            status="already_enrolled",
        )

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
        last_seen_at=datetime.now(
            timezone.utc
        ),
    )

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

    return DeviceEnrollOut(
        device_id=device.id,
        status="active",
    )

@router.post(
    "/devices/{device_id}/revoke",
)
def revoke_device(
    device_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """
    Revoke a trusted device.

    This marks the device unusable for future trust decisions.

    Token/session revocation should later be connected to this endpoint too.
    """

    device = db.scalars(
        select(DeviceKey).where(
            DeviceKey.id == device_id,
            DeviceKey.user_id == user.id,
        )
    ).first()

    if device is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="device not found",
        )

    if device.status == "revoked":
        return {
            "status": "already_revoked",
            "device_id": device.id,
        }

    device.status = "revoked"
    device.revoked_at = datetime.now(
        timezone.utc
    )

    db.commit()

    record_event(
        db,
        user.id,
        "device.revoked",
        {
            "device_id": device.id,
        },
    )

    return {
        "status": "revoked",
        "device_id": device.id,
    }