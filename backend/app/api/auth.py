"""Authentication, signup verification, MFA and device-key registration."""

from __future__ import annotations

import base64
import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Request, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import DEVICE_REMOVED, PASSWORD_CHANGED, get_current_user
from app.services.devices import active_device, tokens_for, web_session_end
from app.core.config import get_settings
from app.core.db import get_db
from app.core.security import (
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    issued_before,
    verify_password,
)
from app.models import (
    DeviceKey,
    NotificationPreference,
    PushToken,
    SignupVerification,
    User,
)
from app.schemas import (
    AuthOptionsOut,
    LoginIn,
    PublicKeyOut,
    RefreshIn,
    RegisterIn,
    SignupCompleteIn,
    SignupStartIn,
    NotificationPrefsIO,
    PushTokenIn,
    DeleteAccountIn,
    PasswordCheckIn,
    SignupResendIn,
    SignupResendOut,
    SignupStartOut,
    SignupVerifyOtpIn,
    SignupVerifyOut,
    TokenOut,
)
from app.services import consent_ledger, play_cancel, review_accounts
from app.services.account_deletion import delete_account
from app.services.audit import record_event
from app.services.keys import trusted_key
from app.services.reminders import send_test_summary
from app.core.ratelimit import limiter
from app.services.notifications import DeliveryError, send_email_otp, send_sms_otp


router = APIRouter()
settings = get_settings()


# =============================================================================
# Signup / OTP configuration
# =============================================================================

OTP_EXPIRY_MINUTES = 5
OTP_MAX_ATTEMPTS = 5


# =============================================================================
# Helpers
# =============================================================================

def _now() -> datetime:
    return datetime.now(timezone.utc)


def _normalize_email(email: str) -> str:
    return email.strip().lower()


def _normalize_mobile(mobile: str) -> str:
    """
    Basic mobile normalization.

    For India:
    9860611156 -> +919860611156
    919860611156 -> +919860611156
    +919860611156 -> +919860611156

    Later we can replace this with phonenumbers library for
    international validation.
    """

    value = mobile.strip()

    value = (
        value.replace(" ", "")
        .replace("-", "")
        .replace("(", "")
        .replace(")", "")
    )

    if value.startswith("+"):
        digits = value[1:]
    else:
        digits = value

    if not digits.isdigit():
        raise HTTPException(
            status_code=422,
            detail="invalid mobile number",
        )

    # India-focused normalization for current product.
    if len(digits) == 10:
        digits = f"91{digits}"

    if len(digits) < 10 or len(digits) > 15:
        raise HTTPException(
            status_code=422,
            detail="invalid mobile number",
        )

    return f"+{digits}"


def _generate_otp() -> str:
    """
    Cryptographically secure six-digit OTP.
    """

    return f"{secrets.randbelow(1_000_000):06d}"


def _otp_hash(
    signup_id: str,
    channel: str,
    otp: str,
) -> str:
    """
    HMAC the OTP using the server secret.

    OTP itself is never stored in the database.
    """

    message = (
        f"{signup_id}:{channel}:{otp}"
    ).encode("utf-8")

    return hmac.new(
        settings.jwt_secret.encode("utf-8"),
        message,
        hashlib.sha256,
    ).hexdigest()


def _verify_otp_hash(
    signup_id: str,
    channel: str,
    otp: str,
    stored_hash: str | None,
) -> bool:
    if not stored_hash:
        return False

    candidate = _otp_hash(
        signup_id,
        channel,
        otp,
    )

    return hmac.compare_digest(
        candidate,
        stored_hash,
    )


def _aware_datetime(
    value: datetime | None,
) -> datetime | None:
    """
    Treat a datetime without a time zone as UTC (a safety net; the
    columns store the time zone).
    """

    if value is None:
        return None

    if value.tzinfo is None:
        return value.replace(
            tzinfo=timezone.utc
        )

    return value


def _send_email_otp(
    email: str,
    otp: str,
) -> None:
    send_email_otp(email, otp)


def _send_mobile_otp(
    mobile: str,
    otp: str,
) -> None:
    send_sms_otp(mobile, otp)


def _require_indian_mobile(mobile: str) -> None:
    """SMS goes through 2Factor.in (India only). Indian mobiles are +91
    followed by ten digits starting 6-9; refusing anything else also stops
    international SMS-pumping fraud."""
    digits = mobile[3:]
    if not (mobile.startswith("+91") and len(digits) == 10 and digits[0] in "6789"):
        raise HTTPException(
            status_code=422,
            detail="enter a 10-digit Indian mobile number",
        )


def _start_resend_cooldown(signup_id: str, channel: str) -> None:
    """Allow one send per channel per cooldown window."""
    limiter.hit(
        f"otp-resend:{signup_id}:{channel}",
        1,
        window_seconds=settings.otp_resend_cooldown_seconds,
    )


def _client_ip(request: Request) -> str:
    return request.client.host if request.client else "unknown"


def _limit_sends(email: str, mobile: str | None) -> None:
    """Cap codes per email and per mobile so nobody can spam a person (or
    run up SMS charges) by restarting signup."""
    per_hour = settings.otp_sends_per_hour_per_contact
    limiter.hit(f"otp-email:{email}", per_hour, window_seconds=3600)
    if mobile:
        limiter.hit(f"otp-mobile:{mobile}", per_hour, window_seconds=3600)


def _account_verified(user: User) -> bool:
    """Email verified, and the mobile too if the account has one. Accounts
    made while SMS is off have no mobile yet."""
    return user.email_verified and (not user.mobile or user.mobile_verified)



def _get_signup(
    db: Session,
    signup_id: str,
) -> SignupVerification:
    signup = db.get(
        SignupVerification,
        signup_id,
    )

    if signup is None:
        raise HTTPException(
            status_code=404,
            detail="signup verification not found",
        )

    return signup


# =============================================================================
# New verified signup flow
# =============================================================================

@router.post(
    "/auth/signup/start",
    response_model=SignupStartOut,
    status_code=status.HTTP_201_CREATED,
)
def signup_start(
    body: SignupStartIn,
    request: Request,
    db: Session = Depends(get_db),
) -> SignupStartOut:
    """
    Begin signup.

    No real User is created yet.

    Instead:
    - email/mobile are validated
    - password is hashed
    - separate OTPs are generated
    - OTP hashes are stored
    - OTPs are sent to email/mobile
    """

    email = _normalize_email(
        str(body.email)
    )

    # ADR-024: a listed App Store review email signs up with the fixed code,
    # email step only; nothing is sent to it.
    review = review_accounts.code_accepted_for(email)

    # While SMS is off, signup is email only: any mobile sent is ignored.
    # Review signups ignore it too (the review accounts have no mobile).
    mobile: str | None = None
    if settings.sms_enabled and not review:
        if not body.mobile:
            raise HTTPException(
                status_code=422,
                detail="enter a 10-digit Indian mobile number",
            )
        mobile = _normalize_mobile(body.mobile)
        _require_indian_mobile(mobile)

    # -------------------------------------------------------------------------
    # Prevent duplicate real accounts
    # -------------------------------------------------------------------------

    limiter.hit(
        f"signup-ip:{_client_ip(request)}",
        settings.signup_starts_per_hour_per_ip,
        window_seconds=3600,
    )

    existing_email = db.scalars(
        select(User).where(
            User.email == email
        )
    ).first()

    if existing_email is not None:
        raise HTTPException(
            status_code=409,
            detail="email already registered",
        )

    if mobile is not None:
        existing_mobile = db.scalars(
            select(User).where(
                User.mobile == mobile
            )
        ).first()

        if existing_mobile is not None:
            raise HTTPException(
                status_code=409,
                detail="mobile already registered",
            )

    # -------------------------------------------------------------------------
    # Remove previous unfinished signup for same email/mobile
    # -------------------------------------------------------------------------

    same_person = SignupVerification.email == email
    if mobile is not None:
        same_person = same_person | (SignupVerification.mobile == mobile)
    old_signups = db.scalars(
        select(SignupVerification).where(same_person)
    ).all()

    for old in old_signups:
        db.delete(old)

    db.flush()

    # -------------------------------------------------------------------------
    # Create pending signup
    # -------------------------------------------------------------------------

    signup = SignupVerification(
        email=email,
        # The column is required; "" marks a signup without a mobile step.
        mobile=mobile or "",
        display_name=body.display_name.strip(),
        password_hash=hash_password(
            body.password
        ),
        email_verified=False,
        mobile_verified=False,
        email_attempts=0,
        mobile_attempts=0,
    )

    db.add(signup)
    db.flush()

    # signup.id now exists.
    _limit_sends(email, mobile)

    email_otp = _generate_otp()
    mobile_otp = _generate_otp()

    expires_at = (
        _now()
        + timedelta(
            minutes=OTP_EXPIRY_MINUTES
        )
    )

    signup.email_otp_hash = (
        _otp_hash(
            signup.id,
            "email",
            email_otp,
        )
    )

    if mobile is not None:
        signup.mobile_otp_hash = _otp_hash(signup.id, "mobile", mobile_otp)
        signup.mobile_otp_expires_at = expires_at

    signup.email_otp_expires_at = (
        expires_at
    )

    db.commit()
    db.refresh(signup)

    # -------------------------------------------------------------------------
    # Deliver OTPs
    # -------------------------------------------------------------------------

    record_event(db, None, "auth.signup.started", {"signup_id": signup.id})

    # The pending signup is kept even if delivery fails, so the user can
    # use "Resend code" instead of starting over.
    if review:
        record_event(db, None, "auth.signup.review_started", {"signup_id": signup.id})
    else:
        try:
            _send_email_otp(email, email_otp)
            _start_resend_cooldown(signup.id, "email")
            if mobile is not None:
                _send_mobile_otp(mobile, mobile_otp)
                _start_resend_cooldown(signup.id, "mobile")
        except DeliveryError as exc:
            record_event(db, None, "auth.otp.send_failed", {"signup_id": signup.id})
            raise HTTPException(
                status_code=502,
                detail=f"{exc}. Please try again in a moment.",
            ) from None


    return SignupStartOut(
        signup_id=signup.id,
        email=signup.email,
        mobile=mobile,
        email_verified=False,
        mobile_verified=False,
    )


# =============================================================================
# Verify Email OTP
# =============================================================================

@router.post(
    "/auth/signup/verify-email",
    response_model=SignupVerifyOut,
)
def verify_signup_email(
    body: SignupVerifyOtpIn,
    db: Session = Depends(get_db),
) -> SignupVerifyOut:
    signup = _get_signup(
        db,
        body.signup_id,
    )

    if signup.email_verified:
        return SignupVerifyOut(
            signup_id=signup.id,
            email_verified=True,
            mobile_verified=(
                signup.mobile_verified
            ),
        )

    if signup.email_attempts >= (
        OTP_MAX_ATTEMPTS
    ):
        raise HTTPException(
            status_code=429,
            detail=(
                "too many email verification "
                "attempts"
            ),
        )

    expires_at = _aware_datetime(
        signup.email_otp_expires_at
    )

    if (
        expires_at is None
        or expires_at < _now()
    ):
        raise HTTPException(
            status_code=400,
            detail=(
                "email verification code "
                "expired"
            ),
        )

    signup.email_attempts += 1

    # ADR-024: a review email takes the fixed code, and only that.
    review = review_accounts.code_accepted_for(signup.email)
    if review:
        valid = review_accounts.code_matches(signup.email, body.otp)
    else:
        valid = _verify_otp_hash(
            signup.id,
            "email",
            body.otp,
            signup.email_otp_hash,
        )

    if not valid:
        db.commit()

        raise HTTPException(
            status_code=400,
            detail=(
                "invalid email verification "
                "code"
            ),
        )

    signup.email_verified = True

    # OTP no longer needed after success.
    signup.email_otp_hash = None
    signup.email_otp_expires_at = None

    db.commit()

    if review:
        record_event(db, None, "auth.signup.review_code_used", {"signup_id": signup.id})

    return SignupVerifyOut(
        signup_id=signup.id,
        email_verified=True,
        mobile_verified=(
            signup.mobile_verified
        ),
    )


# =============================================================================
# Verify Mobile OTP
# =============================================================================

@router.post(
    "/auth/signup/verify-mobile",
    response_model=SignupVerifyOut,
)
def verify_signup_mobile(
    body: SignupVerifyOtpIn,
    db: Session = Depends(get_db),
) -> SignupVerifyOut:
    signup = _get_signup(
        db,
        body.signup_id,
    )

    if not signup.mobile:
        raise HTTPException(
            status_code=409,
            detail="this signup has no mobile step",
        )

    if signup.mobile_verified:
        return SignupVerifyOut(
            signup_id=signup.id,
            email_verified=(
                signup.email_verified
            ),
            mobile_verified=True,
        )

    if signup.mobile_attempts >= (
        OTP_MAX_ATTEMPTS
    ):
        raise HTTPException(
            status_code=429,
            detail=(
                "too many mobile verification "
                "attempts"
            ),
        )

    expires_at = _aware_datetime(
        signup.mobile_otp_expires_at
    )

    if (
        expires_at is None
        or expires_at < _now()
    ):
        raise HTTPException(
            status_code=400,
            detail=(
                "mobile verification code "
                "expired"
            ),
        )

    signup.mobile_attempts += 1

    valid = _verify_otp_hash(
        signup.id,
        "mobile",
        body.otp,
        signup.mobile_otp_hash,
    )

    if not valid:
        db.commit()

        raise HTTPException(
            status_code=400,
            detail=(
                "invalid mobile verification "
                "code"
            ),
        )

    signup.mobile_verified = True

    signup.mobile_otp_hash = None
    signup.mobile_otp_expires_at = None

    db.commit()

    return SignupVerifyOut(
        signup_id=signup.id,
        email_verified=(
            signup.email_verified
        ),
        mobile_verified=True,
    )


# =============================================================================
# Complete verified signup
# =============================================================================

def _record_signup_consents(db: Session, user: User, consents, request: Request) -> None:
    choices = {}
    for c in consents:
        purpose, action = consent_ledger.normalise(c.purpose, c.action)
        if purpose not in consent_ledger.CLIENT_PURPOSES or action not in {"granted", "refused"}:
            raise HTTPException(status_code=422, detail="unknown consent choice")
        if purpose in choices:
            raise HTTPException(status_code=422, detail="a consent was given twice")
        choices[purpose] = (c, action)
    for purpose in consent_ledger.REQUIRED_AT_SIGNUP:
        if purpose not in choices or choices[purpose][1] != "granted":
            raise HTTPException(
                status_code=422,
                detail="The Privacy Notice and the 18+ confirmation are needed to sign up.",
            )
    # ADR-018 amendment (2026-12-23): the trial notice is no longer needed
    # here. The app shows it when the person continues with the free trial
    # on the plan screen and records it then (POST /consent). Older apps
    # that still send it at signup are recorded as before.
    channel, app_version = consent_ledger.client_info(request)
    for purpose, (c, action) in choices.items():
        consent_ledger.append(
            db,
            account_id=user.id,
            email=user.email,
            purpose=purpose,
            action=action,
            notice_version=c.notice_version,
            notice_hash=consent_ledger.check_notice(purpose, c.notice_version, c.notice_hash),
            affirmative_action=c.affirmative_action,
            channel=channel,
            app_version=app_version,
        )


@router.post(
    "/auth/signup/complete",
    response_model=TokenOut,
    status_code=status.HTTP_201_CREATED,
)
def signup_complete(
    body: SignupCompleteIn,
    request: Request,
    db: Session = Depends(get_db),
) -> TokenOut:
    """
    Create the real user only after the email, and the mobile if this
    signup has one, are verified.
    """

    signup = _get_signup(
        db,
        body.signup_id,
    )

    if not signup.email_verified:
        raise HTTPException(
            status_code=400,
            detail=(
                "email verification required"
            ),
        )

    if signup.mobile and not signup.mobile_verified:
        raise HTTPException(
            status_code=400,
            detail=(
                "mobile verification required"
            ),
        )

    mobile = signup.mobile or None

    # Re-check uniqueness to prevent races.
    existing_email = db.scalars(
        select(User).where(
            User.email == signup.email
        )
    ).first()

    if existing_email is not None:
        raise HTTPException(
            status_code=409,
            detail="email already registered",
        )

    if mobile is not None:
        existing_mobile = db.scalars(
            select(User).where(
                User.mobile == mobile
            )
        ).first()

        if existing_mobile is not None:
            raise HTTPException(
                status_code=409,
                detail="mobile already registered",
            )

    user = User(
        email=signup.email,
        mobile=mobile,
        password_hash=(
            signup.password_hash
        ),
        display_name=(
            signup.display_name
        ),
        email_verified=True,
        mobile_verified=mobile is not None,
        status="active",
    )

    db.add(user)
    db.flush()

    user_id = user.id
    email = user.email

    # ADR-015: the consents are saved with the account, in this transaction.
    # If any can't be recorded, no account is created and the app keeps the
    # person on the screen.
    if body.consents is not None:
        _record_signup_consents(db, user, body.consents, request)

    # Pending signup no longer needed.
    db.delete(signup)

    db.commit()
    db.refresh(user)

    record_event(
        db,
        user.id,
        "auth.signup.completed",
        {
            "email": email,
            "mobile": mobile,
            "email_verified": True,
            "mobile_verified": mobile is not None,
        },
    )

    return TokenOut(
        access_token=create_access_token(
            user_id
        ),
        refresh_token=create_refresh_token(
            user_id
        ),
    )


# =============================================================================
# Temporary development register endpoint
# =============================================================================

@router.post(
    "/auth/register",
    response_model=TokenOut,
    status_code=status.HTTP_201_CREATED,
)
def register(
    body: RegisterIn,
    db: Session = Depends(get_db),
) -> TokenOut:
    """
    TEMPORARY DEVELOPMENT BYPASS.

    Creates an account without email/mobile OTP verification.

    Remove this bypass before production and use the verified
    /auth/signup/* flow instead.
    """
    if settings.environment != "development":
        # Unverified signup is a development shortcut only.
        raise HTTPException(status_code=404, detail="not found")


    email = _normalize_email(
        str(body.email)
    )

    # Check email uniqueness.
    existing = db.scalars(
        select(User).where(
            User.email == email
        )
    ).first()

    if existing is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="email already registered",
        )

    user = User(
        email=email,

        # Mobile is not required during temporary development signup.
        mobile=None,

        password_hash=hash_password(
            body.password
        ),

        display_name=body.display_name.strip(),

        # TEMPORARY:
        # pretend verification is complete so the existing login
        # and refresh-token checks continue to work.
        email_verified=True,
        mobile_verified=True,

        status="active",
    )

    db.add(user)

    try:
        db.commit()
    except Exception:
        db.rollback()
        raise

    db.refresh(user)

    record_event(
        db,
        user.id,
        "auth.register.dev_bypass",
        {
            "email": user.email,
            "verification_bypassed": True,
        },
    )

    return TokenOut(
        access_token=create_access_token(
            user.id
        ),
        refresh_token=create_refresh_token(
            user.id
        ),
    )

# =============================================================================
# Login
# =============================================================================

@router.post(
    "/auth/login",
    response_model=TokenOut,
)
def login(
    body: LoginIn,
    db: Session = Depends(get_db),
) -> TokenOut:
    email = _normalize_email(
        str(body.email)
    )

    user = db.scalars(
        select(User).where(
            User.email == email
        )
    ).first()

    if user is None:
        raise HTTPException(
            status_code=401,
            detail="invalid credentials",
        )

    # -------------------------------------------------------------------------
    # Require verified account
    # -------------------------------------------------------------------------

    if not _account_verified(user):
        raise HTTPException(
            status_code=403,
            detail=(
                "email and mobile verification "
                "required"
            ),
        )

    if user.status != "active":
        raise HTTPException(
            status_code=403,
            detail="account inactive",
        )

    now = _now()

    locked_until = _aware_datetime(
        user.locked_until
    )

    if (
        locked_until is not None
        and locked_until > now
    ):
        raise HTTPException(
            status_code=423,
            detail="account locked",
        )

    # -------------------------------------------------------------------------
    # Password verification
    # -------------------------------------------------------------------------

    if not verify_password(
        body.password,
        user.password_hash,
    ):
        user.failed_logins += 1

        if (
            user.failed_logins
            >= settings.max_failed_logins
        ):
            user.locked_until = (
                now
                + timedelta(
                    minutes=(
                        settings.lockout_minutes
                    )
                )
            )

            record_event(
                db,
                user.id,
                "auth.lockout",
                {
                    "email": user.email,
                },
            )

        db.commit()

        raise HTTPException(
            status_code=401,
            detail="invalid credentials",
        )

    # -------------------------------------------------------------------------
    # Optional MFA
    # -------------------------------------------------------------------------

    if user.mfa_enabled:
        if not body.totp:
            return TokenOut(
                access_token="",
                refresh_token="",
                mfa_required=True,
            )

        if not _verify_totp(
            user.totp_secret,
            body.totp,
        ):
            raise HTTPException(
                status_code=401,
                detail="invalid mfa code",
            )

    user.failed_logins = 0
    user.locked_until = None

    db.commit()

    record_event(
        db,
        user.id,
        "auth.login",
        {
            "email": user.email,
        },
    )
    # Tied to this device only if it is one of the user's active devices.
    device = active_device(db, user.id, body.device_id)
    if body.device_id and device is None:
        known = db.get(DeviceKey, body.device_id)
        if known is not None and known.user_id == user.id:
            # A device this account removed may not sign in again: it is told
            # so and deletes its keys (ADR-007). Signing in untied would have
            # let it open its old keys again.
            record_event(db, user.id, "auth.login.removed_device",
                         {"device_id": body.device_id})
            raise HTTPException(status_code=401, detail=DEVICE_REMOVED)
    return tokens_for(user.id, device.id if device else None,
                      web_session_end() if body.client == "web" else None)


# =============================================================================
# Refresh Token
# =============================================================================

@router.post(
    "/auth/token/refresh",
    response_model=TokenOut,
)
def refresh(
    body: RefreshIn,
    db: Session = Depends(get_db),
) -> TokenOut:
    try:
        payload = decode_token(
            body.refresh_token
        )
    except ValueError:
        raise HTTPException(
            status_code=401,
            detail="invalid token",
        ) from None

    if payload.get("type") != "refresh":
        raise HTTPException(
            status_code=401,
            detail="wrong token type",
        )

    user = db.get(
        User,
        payload.get("sub"),
    )

    if user is None:
        raise HTTPException(
            status_code=401,
            detail="user not found",
        )

    if user.status != "active":
        raise HTTPException(
            status_code=403,
            detail="account inactive",
        )

    if issued_before(payload, user.password_changed_at):
        raise HTTPException(status_code=401, detail=PASSWORD_CHANGED)

    if not _account_verified(user):
        raise HTTPException(
            status_code=403,
            detail=(
                "account verification required"
            ),
        )
    device_id = payload.get("did")
    if device_id is not None and active_device(db, user.id, device_id) is None:
        raise HTTPException(status_code=401, detail=DEVICE_REMOVED)
    # A web sign-in keeps its end; refreshing never extends it.
    return tokens_for(user.id, device_id, payload.get("sx"))


# =============================================================================
# Legacy / Compatibility Key Registration
# =============================================================================

@router.post(
    "/keys",
    status_code=status.HTTP_410_GONE,
    include_in_schema=False,
)
def register_key(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Retired (ADR-005 F1). Encryption keys are set once, by /crypto/setup,
    and never replaced through this endpoint: letting any signed-in session
    register a newer key let a stolen login receive everything shared with
    the user afterwards. Attempts are audit-logged."""
    record_event(db, user.id, "keys.register.rejected", {})
    raise HTTPException(
        status_code=status.HTTP_410_GONE,
        detail="Key registration moved to /crypto/setup (ADR-005).",
    )


# =============================================================================
# Current User
# =============================================================================

@router.get("/auth/me")
def me(
    user: User = Depends(
        get_current_user
    ),
) -> dict:
    return {
        "id": user.id,
        "email": user.email,
        "mobile": user.mobile,
        "display_name": user.display_name,
        "email_verified": (
            user.email_verified
        ),
        "mobile_verified": (
            user.mobile_verified
        ),
    }


# =============================================================================
# Public Encryption Key
# =============================================================================

@router.get(
    "/keys/{user_id}/public",
    response_model=PublicKeyOut,
)
def get_public_key(
    user_id: str,
    _: User = Depends(
        get_current_user
    ),
    db: Session = Depends(get_db),
) -> PublicKeyOut:
    # Only the key fixed at crypto setup (ADR-005 F1).
    key = trusted_key(db, user_id)

    if key is None:
        raise HTTPException(
            status_code=404,
            detail="no key",
        )

    return PublicKeyOut(
        user_id=user_id,
        version=key.version,
        public_key=_b64e(
            key.public_key
        ),
        alg=key.alg,
    )


# =============================================================================
# Utility functions
# =============================================================================

def _b64d(value: str) -> bytes:
    try:
        return base64.b64decode(
            value,
            validate=True,
        )
    except Exception as exc:
        raise HTTPException(
            status_code=422,
            detail="invalid base64 payload",
        ) from exc


def _b64e(value: bytes) -> str:
    return base64.b64encode(
        value
    ).decode("ascii")


def _verify_totp(
    secret: str | None,
    code: str,
) -> bool:
    if not secret:
        return False

    try:
        import pyotp

        return pyotp.TOTP(
            secret
        ).verify(
            code,
            valid_window=1,
        )
    except Exception:
        return False


# =============================================================================
# Resend a signup code
# =============================================================================


@router.get("/auth/options", response_model=AuthOptionsOut)
def auth_options() -> AuthOptionsOut:
    """What sign-up and recovery ask for, so the app can hide the mobile
    steps while SMS is off."""
    return AuthOptionsOut(sms_enabled=settings.sms_enabled)


@router.post("/auth/signup/resend", response_model=SignupResendOut)
def resend_signup_code(
    body: SignupResendIn,
    db: Session = Depends(get_db),
) -> SignupResendOut:
    """Send a fresh code for one channel. The old code stops working and the
    attempt counter resets; sends are capped per contact per hour."""
    signup = _get_signup(db, body.signup_id)
    channel = body.channel
    if channel == "mobile" and not signup.mobile:
        raise HTTPException(status_code=409, detail="this signup has no mobile step")
    if getattr(signup, f"{channel}_verified"):
        raise HTTPException(status_code=409, detail=f"{channel} already verified")

    _start_resend_cooldown(signup.id, channel)
    per_hour = settings.otp_sends_per_hour_per_contact
    contact = signup.email if channel == "email" else signup.mobile
    limiter.hit(f"otp-{channel}:{contact}", per_hour, window_seconds=3600)

    otp = _generate_otp()
    setattr(signup, f"{channel}_otp_hash", _otp_hash(signup.id, channel, otp))
    setattr(
        signup,
        f"{channel}_otp_expires_at",
        _now() + timedelta(minutes=OTP_EXPIRY_MINUTES),
    )
    setattr(signup, f"{channel}_attempts", 0)
    db.commit()

    # ADR-024: nothing is sent to a review email; its code is the fixed one.
    if channel == "email" and review_accounts.code_accepted_for(signup.email):
        return SignupResendOut(
            signup_id=signup.id,
            channel=channel,
            resend_after_seconds=settings.otp_resend_cooldown_seconds,
        )

    try:
        if channel == "email":
            _send_email_otp(signup.email, otp)
        else:
            _send_mobile_otp(signup.mobile, otp)
    except DeliveryError as exc:
        record_event(
            db, None, "auth.otp.send_failed", {"signup_id": signup.id, "channel": channel}
        )
        raise HTTPException(
            status_code=502, detail=f"{exc}. Please try again in a moment."
        ) from None

    record_event(db, None, "auth.otp.resent", {"signup_id": signup.id, "channel": channel})
    return SignupResendOut(
        signup_id=signup.id,
        channel=channel,
        resend_after_seconds=settings.otp_resend_cooldown_seconds,
    )


# =============================================================================
# Notification preferences
# =============================================================================


@router.get("/me/notification-preferences", response_model=NotificationPrefsIO)
def get_notification_preferences(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> NotificationPrefsIO:
    pref = db.get(NotificationPreference, user.id)
    return NotificationPrefsIO(email_summary=pref.email_summary if pref else True)


@router.put("/me/notification-preferences", response_model=NotificationPrefsIO)
def set_notification_preferences(
    body: NotificationPrefsIO,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> NotificationPrefsIO:
    pref = db.get(NotificationPreference, user.id)
    if pref is None:
        pref = NotificationPreference(user_id=user.id)
        db.add(pref)
    pref.email_summary = body.email_summary
    pref.updated_at = _now()
    db.commit()
    record_event(
        db, user.id, "notifications.preferences", {"email_summary": body.email_summary}
    )
    return NotificationPrefsIO(email_summary=pref.email_summary)


# =============================================================================
# Delete account
# =============================================================================


@router.post("/me/delete-account")
def delete_my_account(
    body: DeleteAccountIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Permanently delete the account and everything the user created.

    Requires the password again (a stolen session token alone can't do it)
    and the word DELETE.
    """
    limiter.hit(f"delete-account:{user.id}", 5, window_seconds=3600)
    if body.confirm != "DELETE":
        raise HTTPException(status_code=422, detail='Type DELETE to confirm.')
    tokens = [t.get_secret_value() for t in body.play_tokens]
    if not play_cancel.valid_tokens(tokens):
        raise HTTPException(status_code=422, detail="Invalid purchase details.")
    if not verify_password(body.password, user.password_hash):
        record_event(db, user.id, "account.delete_denied", {"reason": "wrong password"})
        raise HTTPException(status_code=403, detail="Incorrect password.")

    # Cancel the Google Play subscription first (ADR-018 decision 11). If
    # that fails nothing is deleted: the person chooses what to do.
    cancelled: list[str] = []
    if tokens and play_cancel.enabled() and not body.skip_play_cancel:
        result = play_cancel.cancel_for_deletion(db, user, tokens)
        cancelled = result.cancelled
        db.commit()
        for purchase_id in cancelled:
            record_event(db, user.id, "plan.play_cancelled_at_deletion",
                         {"purchase_id": purchase_id})
        if result.failed:
            record_event(db, user.id, "plan.play_cancel_failed",
                         {"purchases": len(result.failed)})
            raise HTTPException(status_code=409,
                                detail="We couldn't cancel your Google Play subscription.")
    elif tokens and body.skip_play_cancel:
        record_event(db, user.id, "plan.play_cancel_skipped", {})

    counts = delete_account(db, user)
    out = {"deleted": True, **counts}
    if tokens:
        out["play_cancelled"] = len(cancelled)
    return out


# =============================================================================
# App lock (ADR-009)
# =============================================================================

CHECK_PASSWORD_TRIES = 10
CHECK_PASSWORD_WINDOW = 15 * 60


@router.post("/auth/check-password", status_code=204, response_class=Response)
def check_password(
    body: PasswordCheckIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """Unlock the app: is this the signed-in user's password? Issues no
    tokens and changes nothing. The app signs out after 5 wrong tries; the
    server also limits tries per user."""
    limiter.hit(
        f"check-password:{user.id}", CHECK_PASSWORD_TRIES, window_seconds=CHECK_PASSWORD_WINDOW
    )
    if not verify_password(body.password, user.password_hash):
        record_event(db, user.id, "auth.check_password.wrong", {})
        raise HTTPException(status_code=403, detail="Incorrect password.")
    return Response(status_code=204)


@router.post("/me/reminders/test-email")
def send_test_reminder_email(
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Send the daily summary now, so the user can check it arrives."""
    limiter.hit(f"test-email:{user.id}", 3, window_seconds=3600)
    try:
        counts = send_test_summary(db, user)
    except DeliveryError as exc:
        raise HTTPException(status_code=502, detail=f"{exc}.") from None
    return {"sent_to": user.email, **counts}


# =============================================================================
# Push notification tokens (one per device)
# =============================================================================


@router.post("/me/push-tokens", status_code=204, response_class=Response)
def register_push_token(
    body: PushTokenIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """Register this device for push. A token moves to whoever signs in last."""
    existing = db.scalars(select(PushToken).where(PushToken.token == body.token)).first()
    if existing is None:
        db.add(PushToken(user_id=user.id, token=body.token, platform=body.platform))
    else:
        existing.user_id = user.id
        existing.platform = body.platform
        existing.last_seen_at = _now()
    db.commit()
    return Response(status_code=204)


@router.post("/me/push-tokens/remove", status_code=204, response_class=Response)
def remove_push_token(
    body: PushTokenIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """Called on sign-out so the device stops getting this user's pushes."""
    token = db.scalars(
        select(PushToken).where(PushToken.token == body.token, PushToken.user_id == user.id)
    ).first()
    if token is not None:
        db.delete(token)
        db.commit()
    return Response(status_code=204)
