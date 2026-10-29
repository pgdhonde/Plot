"""Account recovery with backup codes (ADR-006).

The device turns each of the user's 10 backup codes into a one-way lookup ID
and a copy of the root key (URK) locked with that code. The server stores only
those; it never sees a code and cannot open a copy.

Recovering on a new device needs three things:
1. signing in (email + password) — the normal login;
2. the codes sent by email **and** SMS (`/recovery/start` → `/recovery/verify`),
   which give a short-lived recovery token;
3. one backup code: the device fetches that code's locked copy with the token
   (`/recovery/package`), opens it locally, and enrols itself
   (`/devices/enroll` with the token), which uses up the code.

The user is alerted as soon as a code's locked copy is handed out (step 3),
not when the device enrols: a device that stops after opening the copy
already has the root key.
"""
from __future__ import annotations

import base64
import binascii
import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.api import auth
from app.api.deps import get_current_user
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.core.security import verify_password
from app.models import (
    AccountCryptoProfile,
    RecoveryCode,
    RecoveryPackage,
    RecoverySession,
    User,
)
from app.schemas import (
    RecoveryCodesIn,
    RecoveryCodesStatusOut,
    RecoveryPackageIn,
    BackupCodePackageOut,
    RecoveryStartOut,
    RecoveryTokenOut,
    RecoveryVerifyIn,
)
from app.services.audit import record_event
from app.services.notifications import DeliveryError, send_email
from app.services.push import notify_user

router = APIRouter()

OTP_TTL = timedelta(minutes=10)
TOKEN_TTL = timedelta(minutes=10)
OTP_MAX_ATTEMPTS = 5
# Backup-code tries per user (ADR-006): 5 an hour, 10 a day.
CODE_TRIES_PER_HOUR = 5
CODE_TRIES_PER_DAY = 10
WRAPPED_URK_BYTES = 32 + 16  # URK + AES-GCM tag
NONCE_BYTES = 12


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(value: datetime | None) -> datetime | None:
    if value is not None and value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def _decode(value: str, size: int, what: str) -> bytes:
    try:
        raw = base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail=f"{what} must be base64") from None
    if len(raw) != size:
        raise HTTPException(status_code=422, detail=f"{what} has the wrong length")
    return raw


def _token_hash(token: str) -> str:
    return hmac.new(
        get_settings().jwt_secret.encode(), f"recovery-token:{token}".encode(), hashlib.sha256
    ).hexdigest()


def _hint_email(email: str) -> str:
    name, _, domain = email.partition("@")
    return f"{name[:2]}…@{domain}"


def _hint_mobile(mobile: str | None) -> str:
    return f"…{mobile[-4:]}" if mobile else ""


def _profile(db: Session, user: User) -> AccountCryptoProfile:
    profile = db.scalars(
        select(AccountCryptoProfile).where(AccountCryptoProfile.user_id == user.id)
    ).first()
    if profile is None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Set up encryption on your device first.",
        )
    return profile


def _unused_codes(db: Session, user_id: str) -> list[RecoveryCode]:
    return list(
        db.scalars(
            select(RecoveryCode).where(
                RecoveryCode.user_id == user_id, RecoveryCode.used_at.is_(None)
            )
        )
    )


# ---------------------------------------------------------------------------
# Managing the codes (from a device that already holds the keys)
# ---------------------------------------------------------------------------


@router.put("/crypto/recovery-codes", response_model=RecoveryCodesStatusOut)
def replace_recovery_codes(
    body: RecoveryCodesIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecoveryCodesStatusOut:
    """Replace the whole set with 10 new codes; every old code stops working."""
    limiter.hit(f"recovery-codes:{user.id}", 5, window_seconds=3600)
    if not verify_password(body.password, user.password_hash):
        record_event(db, user.id, "recovery.codes.bad_password", {})
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Wrong password.")
    _profile(db, user)

    ids = [c.lookup_id for c in body.codes]
    if len(set(ids)) != len(ids):
        raise HTTPException(status_code=422, detail="codes must be different")
    rows = [
        RecoveryCode(
            user_id=user.id,
            lookup_id=c.lookup_id,
            wrapped_urk=_decode(c.wrapped_urk, WRAPPED_URK_BYTES, "wrapped_urk"),
            nonce=_decode(c.nonce, NONCE_BYTES, "nonce"),
        )
        for c in body.codes
    ]
    taken = db.scalars(
        select(RecoveryCode.lookup_id).where(
            RecoveryCode.lookup_id.in_(ids), RecoveryCode.user_id != user.id
        )
    ).first()
    if taken is not None:
        raise HTTPException(status_code=409, detail="Please make new codes and try again.")

    db.execute(delete(RecoveryCode).where(RecoveryCode.user_id == user.id))
    # The never-shown recovery key from signup is retired (ADR-006 §5, §7).
    db.execute(delete(RecoveryPackage).where(RecoveryPackage.user_id == user.id))
    db.flush()
    db.add_all(rows)
    db.commit()
    record_event(db, user.id, "recovery.codes.replaced", {"count": len(rows)})
    return RecoveryCodesStatusOut(total=len(rows), unused=len(rows), created_at=_now())


@router.get("/crypto/recovery-codes/status", response_model=RecoveryCodesStatusOut)
def recovery_codes_status(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecoveryCodesStatusOut:
    codes = list(db.scalars(select(RecoveryCode).where(RecoveryCode.user_id == user.id)))
    return RecoveryCodesStatusOut(
        total=len(codes),
        unused=sum(1 for c in codes if c.used_at is None),
        created_at=min((c.created_at for c in codes), default=None),
    )


# ---------------------------------------------------------------------------
# Recovering on a new device
# ---------------------------------------------------------------------------


@router.post("/recovery/start", response_model=RecoveryStartOut)
def start_recovery(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecoveryStartOut:
    """Send a code to the verified email, and one to the verified mobile
    while SMS is on and the account has one. Without the SMS code, recovery is
    the email code plus a backup code (an operator decision while SMS is off)."""
    limiter.hit(f"recovery-start:{user.id}", 3, window_seconds=3600)
    _profile(db, user)
    if not _unused_codes(db, user.id):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="No backup codes are set up for this account.",
        )
    if not user.email_verified:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A verified email is needed to recover.",
        )
    use_sms = get_settings().sms_enabled and bool(user.mobile) and user.mobile_verified

    session = RecoverySession(
        user_id=user.id,
        email_otp_hash="",
        mobile_otp_hash="",
        otp_expires_at=_now() + OTP_TTL,
    )
    db.add(session)
    db.flush()
    email_otp = auth._generate_otp()
    mobile_otp = auth._generate_otp()
    session.email_otp_hash = auth._otp_hash(session.id, "recovery-email", email_otp)
    # "": this recovery has no SMS code (decided here, when it starts).
    if use_sms:
        session.mobile_otp_hash = auth._otp_hash(session.id, "recovery-mobile", mobile_otp)
    db.commit()
    try:
        auth._send_email_otp(user.email, email_otp)
        if use_sms:
            auth._send_mobile_otp(user.mobile, mobile_otp)
    except DeliveryError as exc:
        record_event(db, user.id, "recovery.otp.send_failed", {"recovery_id": session.id})
        raise HTTPException(
            status_code=502, detail=f"{exc}. Please try again in a moment."
        ) from None
    record_event(
        db, user.id, "recovery.started", {"recovery_id": session.id, "sms": use_sms}
    )
    return RecoveryStartOut(
        recovery_id=session.id,
        email_hint=_hint_email(user.email),
        mobile_hint=_hint_mobile(user.mobile) if use_sms else None,
    )


@router.post("/recovery/verify", response_model=RecoveryTokenOut)
def verify_recovery(
    body: RecoveryVerifyIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecoveryTokenOut:
    """The codes right → a short-lived recovery token."""
    session = db.get(RecoverySession, body.recovery_id)
    if session is None or session.user_id != user.id or session.completed_at:
        raise HTTPException(status_code=404, detail="not found")
    if _aware(session.otp_expires_at) < _now() or session.otp_attempts >= OTP_MAX_ATTEMPTS:
        raise HTTPException(status_code=410, detail="These codes have expired. Start again.")
    session.otp_attempts += 1
    ok = auth._verify_otp_hash(
        session.id, "recovery-email", body.email_otp, session.email_otp_hash
    )
    # The SMS code is needed exactly when one was sent at the start.
    if session.mobile_otp_hash:
        ok &= auth._verify_otp_hash(
            session.id, "recovery-mobile", body.mobile_otp or "", session.mobile_otp_hash
        )
    if not ok:
        db.commit()
        record_event(db, user.id, "recovery.otp.wrong", {"recovery_id": session.id})
        raise HTTPException(status_code=400, detail="The codes don't match.")
    token = secrets.token_urlsafe(32)
    session.token_hash = _token_hash(token)
    session.token_expires_at = _now() + TOKEN_TTL
    db.commit()
    record_event(db, user.id, "recovery.verified", {"recovery_id": session.id})
    return RecoveryTokenOut(recovery_token=token, expires_in=int(TOKEN_TTL.total_seconds()))


def active_recovery_session(db: Session, user: User, token: str) -> RecoverySession:
    """The user's verified, unexpired, unfinished recovery for `token`."""
    session = db.scalars(
        select(RecoverySession).where(
            RecoverySession.user_id == user.id,
            RecoverySession.token_hash == _token_hash(token),
        )
    ).first()
    if (
        session is None
        or session.completed_at is not None
        or _aware(session.token_expires_at) is None
        or _aware(session.token_expires_at) < _now()
    ):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Recovery has expired. Start again.",
        )
    return session


@router.post("/recovery/package", response_model=BackupCodePackageOut)
def recovery_package(
    body: RecoveryPackageIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> BackupCodePackageOut:
    """The locked root key for one backup code, plus the account key it
    opens. All ciphertext: only the code (on the device) can open it."""
    active_recovery_session(db, user, body.recovery_token)
    limiter.hit(f"recovery-code-hour:{user.id}", CODE_TRIES_PER_HOUR, window_seconds=3600)
    limiter.hit(f"recovery-code-day:{user.id}", CODE_TRIES_PER_DAY, window_seconds=86400)
    code = db.scalars(
        select(RecoveryCode).where(
            RecoveryCode.user_id == user.id,
            RecoveryCode.lookup_id == body.lookup_id,
            RecoveryCode.used_at.is_(None),
        )
    ).first()
    if code is None or code.wrapped_urk is None or code.nonce is None:
        record_event(db, user.id, "recovery.code.wrong", {})
        raise HTTPException(
            status_code=404, detail="That backup code isn't valid or was already used."
        )
    profile = _profile(db, user)
    alert_code_used(db, user)
    return BackupCodePackageOut(
        wrapped_urk=_b64(code.wrapped_urk),
        nonce=_b64(code.nonce),
        account_public_key=_b64(profile.public_key),
        encrypted_account_private_key=_b64(profile.encrypted_private_key),
        private_key_nonce=_b64(profile.private_key_nonce),
    )


def complete_recovery(db: Session, user: User, token: str, lookup_id: str) -> None:
    """Called by device enrolment: uses up the code, ends the recovery and
    alerts the user. The caller commits."""
    session = active_recovery_session(db, user, token)
    code = db.scalars(
        select(RecoveryCode).where(
            RecoveryCode.user_id == user.id,
            RecoveryCode.lookup_id == lookup_id,
            RecoveryCode.used_at.is_(None),
        )
    ).first()
    if code is None:
        raise HTTPException(
            status_code=404, detail="That backup code isn't valid or was already used."
        )
    code.used_at = _now()
    code.wrapped_urk = None
    code.nonce = None
    session.completed_at = _now()


def alert_code_used(db: Session, user: User) -> None:
    """Email and push: 'a backup code was used on a new device'."""
    record_event(db, user.id, "recovery.code.opened", {})
    notify_user(db, user.id, "recovered")
    try:
        send_email(
            user.email,
            "A backup code was used to open your Tijori account",
            "One of your Tijori backup codes was just used to open your account "
            "on a new device.\n\nIf this was you, there is nothing to do; cross "
            "off the code you used. If it was not you, sign in to Tijori now, "
            "change your password and make new backup codes (More → Recovery).",
        )
    except Exception:  # noqa: BLE001 — an alert problem must not undo recovery
        record_event(db, user.id, "recovery.alert_failed", {})
