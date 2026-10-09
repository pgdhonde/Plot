"""One-time-code delivery: SMS via 2Factor.in, email via SMTP (Gmail).

The server generates and verifies every code itself (see app/api/auth.py);
providers only deliver it. Nothing here may log a code or a credential —
note the 2Factor API key is part of the request URL, so URLs are never logged
or put in exception messages.

In development, when a provider isn't configured, codes are printed to the
server console instead so the flow can be tested without sending anything.
"""
from __future__ import annotations

import json
import logging
import smtplib
import ssl
import urllib.error
import urllib.parse
import urllib.request
from email.message import EmailMessage

from app.core.config import get_settings

log = logging.getLogger("tijori.notifications")


class DeliveryError(Exception):
    """The code could not be delivered; safe to show a generic message."""


def _dev_console(channel: str, to: str, otp: str) -> bool:
    """Print the code in development when the provider isn't configured."""
    if get_settings().environment != "development":
        return False
    # Development only: never reached in staging/production.
    print(f"[DEV ONLY] {channel} code for {to}: {otp}", flush=True)  # noqa: T201
    return True


# =============================================================================
# SMS — 2Factor.in
# =============================================================================


def send_sms_otp(mobile_e164: str, otp: str) -> None:
    """Send `otp` to an Indian mobile (+91XXXXXXXXXX) using 2Factor.in.

    Uses 2Factor's "custom OTP" call so the value stays the one we generated
    and verify: GET {base}/{api_key}/SMS/{number}/{otp}/{template}.
    """
    settings = get_settings()
    if not settings.twofactor_api_key:
        if _dev_console("SMS", mobile_e164, otp):
            return
        raise DeliveryError("SMS provider not configured")

    number = mobile_e164.lstrip("+")
    parts = [settings.twofactor_api_key, "SMS", number, otp]
    if settings.twofactor_template:
        parts.append(settings.twofactor_template)
    url = settings.twofactor_base_url.rstrip("/") + "/" + "/".join(
        urllib.parse.quote(p, safe="") for p in parts
    )

    try:
        # Fixed https host from settings, not user input.
        with urllib.request.urlopen(url, timeout=10) as res:  # noqa: S310
            body = json.loads(res.read().decode() or "{}")
    except urllib.error.HTTPError as exc:
        # The URL contains the API key: log only the status code.
        log.warning("2Factor SMS failed with HTTP %s", exc.code)
        raise DeliveryError("SMS could not be sent") from None
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError):
        log.warning("2Factor SMS failed: provider unreachable or bad response")
        raise DeliveryError("SMS could not be sent") from None

    if body.get("Status") != "Success":
        # "Details" is a provider message (e.g. invalid number), not secret.
        log.warning("2Factor SMS rejected: %s", str(body.get("Details"))[:200])
        raise DeliveryError("SMS could not be sent")


# =============================================================================
# Email — SMTP (Gmail)
# =============================================================================


def send_email(to: str, subject: str, text: str, html: str | None = None) -> None:
    """Send one email over SMTP with STARTTLS (Gmail: smtp.gmail.com:587)."""
    settings = get_settings()
    if not (settings.smtp_username and settings.smtp_password):
        if get_settings().environment == "development":
            # Development only: never reached in staging/production.
            print(f"[DEV ONLY] Email to {to}: {subject}\n{text}", flush=True)  # noqa: T201
            return
        raise DeliveryError("email provider not configured")

    msg = EmailMessage()
    msg["Subject"] = subject
    msg["From"] = settings.smtp_from or settings.smtp_username
    msg["To"] = to
    msg.set_content(text)
    if html:
        msg.add_alternative(html, subtype="html")

    try:
        context = ssl.create_default_context()
        with smtplib.SMTP(settings.smtp_host, settings.smtp_port, timeout=15) as smtp:
            smtp.starttls(context=context)
            smtp.login(settings.smtp_username, settings.smtp_password)
            smtp.send_message(msg)
    except smtplib.SMTPAuthenticationError:
        log.error("SMTP login failed: check TIJORI_SMTP_USERNAME / app password")
        raise DeliveryError("email could not be sent") from None
    except (smtplib.SMTPException, OSError) as exc:
        log.warning("SMTP send failed: %s", type(exc).__name__)
        raise DeliveryError("email could not be sent") from None


def send_email_otp(email: str, otp: str) -> None:
    """Send a signup verification code by email."""
    settings = get_settings()
    if not (settings.smtp_username and settings.smtp_password):
        if _dev_console("Email", email, otp):
            return
        raise DeliveryError("email provider not configured")
    send_email(
        email,
        f"{otp} is your Tijori verification code",
        f"Your Tijori verification code is {otp}.\n\n"
        "It expires in 5 minutes. If you didn't try to create a Tijori "
        "account, you can ignore this email — no account is created without "
        "this code.\n\n"
        "Tijori will never ask you for this code by phone or chat.\n",
        f"""\
<p>Your Tijori verification code is</p>
<p style="font-size:28px;font-weight:700;letter-spacing:6px">{otp}</p>
<p>It expires in 5 minutes. If you didn't try to create a Tijori account,
you can ignore this email — no account is created without this code.</p>
<p style="color:#666">Tijori will never ask you for this code by phone or chat.</p>
""",
    )
