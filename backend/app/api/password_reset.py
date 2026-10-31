"""Forgot password: reset it with a code sent to the account's email (and
its mobile while SMS is on).

The password only signs in and confirms sensitive actions; it never unlocks
encrypted data, which is opened by keys kept on each device. So a reset loses
nothing, and someone who takes over the email still can't read records on a
new device without linking it or a backup code.

No table: [start] returns a short-lived signed reset ticket holding keyed
hashes of the codes and of the current password hash. The ticket stops
working once the password changes, so it can be used once. Changing the
password signs out every other device (tokens issued before it are refused).
"""
from __future__ import annotations

import hashlib
import hmac
import secrets
import uuid
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.core.security import create_signed_token, decode_token, hash_password
from app.models import User
from app.schemas import PasswordResetCompleteIn, PasswordResetStartIn, PasswordResetStartOut
from app.services.audit import record_event
from app.services.notifications import DeliveryError, send_email, send_sms_otp
from app.services.push import notify_user

router = APIRouter()
settings = get_settings()

RESET_MINUTES = 10
RESET_TRIES = 5
TOKEN_TYPE = "pwreset"  # noqa: S105 - a ticket type, not a secret


def _mac(*parts: str) -> str:
    return hmac.new(
        settings.jwt_secret.encode(), "|".join(("pwreset", *parts)).encode(), hashlib.sha256
    ).hexdigest()


def _code() -> str:
    return f"{secrets.randbelow(1_000_000):06d}"


def _client_ip(request: Request) -> str:
    return request.client.host if request.client else "unknown"


def _send_code(email: str, code: str) -> None:
    send_email(
        email,
        f"{code} is your Tijori password reset code",
        f"Your Tijori password reset code is {code}.\n\n"
        f"It expires in {RESET_MINUTES} minutes. If you didn't ask to reset your "
        "password, ignore this email — your password stays as it is.\n\n"
        "Tijori will never ask you for this code by phone or chat.\n",
        f"""\
<p>Your Tijori password reset code is</p>
<p style="font-size:28px;font-weight:700;letter-spacing:6px">{code}</p>
<p>It expires in {RESET_MINUTES} minutes. If you didn't ask to reset your password,
ignore this email — your password stays as it is.</p>
<p style="color:#666">Tijori will never ask you for this code by phone or chat.</p>
""",
    )


@router.post("/auth/password-reset/start", response_model=PasswordResetStartOut)
def start_reset(
    body: PasswordResetStartIn, request: Request, db: Session = Depends(get_db)
) -> PasswordResetStartOut:
    """Sends a reset code. The answer is the same whether or not the email has
    an account, so this can't be used to find out who uses Tijori."""
    email = str(body.email).strip().lower()
    limiter.hit(f"pwreset-ip:{_client_ip(request)}", settings.signup_starts_per_hour_per_ip,
                window_seconds=3600)
    limiter.hit(f"pwreset-resend:{email}", 1, window_seconds=settings.otp_resend_cooldown_seconds)
    limiter.hit(f"otp-email:{email}", settings.otp_sends_per_hour_per_contact,
                window_seconds=3600)

    user = db.scalars(select(User).where(User.email == email)).first()
    real = user is not None and user.status == "active" and user.email_verified
    sms = settings.sms_enabled and real and bool(user.mobile) and user.mobile_verified
    subject = user.id if real else uuid.uuid4().hex
    email_code, sms_code = _code(), _code()
    claims = {
        "c": _mac(subject, "email", email_code),
        # Tied to the current password: the ticket dies once it changes.
        "ph": _mac(subject, "password", user.password_hash if real else secrets.token_hex()),
    }
    if sms:
        claims["m"] = _mac(subject, "mobile", sms_code)
    ticket = create_signed_token(
        subject, TOKEN_TYPE, timedelta(minutes=RESET_MINUTES), claims
    )
    if real:
        try:
            _send_code(email, email_code)
            if sms:
                send_sms_otp(user.mobile, sms_code)
        except DeliveryError as exc:
            raise HTTPException(
                status_code=502, detail=f"{exc}. Please try again in a moment."
            ) from None
        record_event(db, user.id, "auth.password_reset.requested", {"sms": sms})
    return PasswordResetStartOut(
        reset_id=ticket,
        # The same for every email, so it says nothing about the account. An
        # account without a verified mobile isn't asked for the SMS code.
        needs_sms=settings.sms_enabled,
        resend_after_seconds=settings.otp_resend_cooldown_seconds,
    )


@router.post("/auth/password-reset/complete", status_code=204, response_class=Response)
def complete_reset(body: PasswordResetCompleteIn, db: Session = Depends(get_db)) -> Response:
    """The right code(s) → the new password. Every other device is signed out;
    the device keys stay, so signing in again opens everything as before."""
    try:
        payload = decode_token(body.reset_id)
    except ValueError:
        raise HTTPException(
            status_code=410, detail="This code has expired. Send a new one."
        ) from None
    if payload.get("type") != TOKEN_TYPE:
        raise HTTPException(status_code=400, detail="That code doesn't match.")
    limiter.hit(f"pwreset-try:{payload.get('jti')}", RESET_TRIES, window_seconds=3600)

    subject = str(payload.get("sub"))
    user = db.get(User, subject)
    ok = user is not None and user.status == "active"
    ok = ok and hmac.compare_digest(
        str(payload.get("ph", "")), _mac(subject, "password", user.password_hash)
    )
    ok = ok and hmac.compare_digest(
        str(payload.get("c", "")), _mac(subject, "email", body.email_code)
    )
    if "m" in payload:
        ok = ok and hmac.compare_digest(
            str(payload["m"]), _mac(subject, "mobile", body.mobile_code or "")
        )
    if not ok:
        raise HTTPException(status_code=400, detail="That code doesn't match.")

    user.password_hash = hash_password(body.new_password)
    user.password_changed_at = datetime.now(timezone.utc)
    user.failed_logins = 0
    user.locked_until = None
    db.commit()
    record_event(db, user.id, "auth.password_reset.completed", {})
    notify_user(db, user.id, "password_changed")
    try:
        when = datetime.now(timezone.utc).strftime("%d %b %Y, %H:%M UTC")
        send_email(
            user.email,
            "Your Tijori password was changed",
            f"Your Tijori password was changed on {when}.\n\n"
            "If this wasn't you, reset your password now from the Tijori sign-in "
            "screen and check Your devices.\n",
        )
    except DeliveryError:
        pass  # the change is done; the alert is best effort
    return Response(status_code=204)
