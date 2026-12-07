"""Push notifications through Firebase Cloud Messaging (HTTP v1).

Pushes carry only generic text ("Something was shared with you in Tijori"):
they travel through Google's servers, and record contents are encrypted and
unknown to this server anyway. The app opens the right screen from `kind`.

Configure with TIJORI_FCM_CREDENTIALS_FILE (Firebase service-account JSON).
Without it, development prints pushes to the console and other environments
skip them; a push failure never fails the request that triggered it.
"""
from __future__ import annotations

import json
import logging
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

import jwt
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import PushToken

log = logging.getLogger("tijori.push")

_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
_TOKEN_URL = "https://oauth2.googleapis.com/token"  # noqa: S105 - endpoint, not a secret

# What each event says. Never include names, titles or amounts.
MESSAGES = {
    "shared": ("Tijori", "Something was shared with you in Tijori"),
    "delivery": ("Tijori", "A document is waiting in your Tijori inbox"),
    "partner_connection": ("Tijori", "A partner wants to connect with you on Tijori"),
    "delivery_expiring": (
        "Tijori", "Documents waiting for you in Tijori will be deleted in a few days",
    ),
    "support_reply": ("Tijori", "Tijori replied to your message"),
    "task": ("Tijori", "A family task was assigned to you"),
    "review": ("Tijori", "A family task is ready for your review"),
    "recovered": ("Tijori", "A backup code was used to open your account on a new device"),
    "device_removed": ("Tijori", "A device was removed from your account"),
    "device_linked": ("Tijori", "A new device was linked to your account"),
    "password_changed": ("Tijori", "Your Tijori password was changed"),
    # Plans (ADR-018): the body is set per reminder (counts only).
    "plan_ending": ("Tijori", "Your Tijori plan ends soon"),
    "confirm_request": ("Tijori", "A family member wants to confirm it's really you. Open Tijori to check together."),
}

_lock = threading.Lock()
_access: dict[str, object] = {"token": None, "expires": 0.0}


def _credentials() -> dict | None:
    path = get_settings().fcm_credentials_file
    if not path:
        return None
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        log.error("FCM credentials file can't be read: check TIJORI_FCM_CREDENTIALS_FILE")
        return None


def _access_token(creds: dict) -> str:
    """OAuth2 token for FCM from the service account (cached ~55 minutes)."""
    with _lock:
        if _access["token"] and time.time() < float(_access["expires"]):
            return str(_access["token"])
        now = int(time.time())
        assertion = jwt.encode(
            {
                "iss": creds["client_email"],
                "scope": _SCOPE,
                "aud": _TOKEN_URL,
                "iat": now,
                "exp": now + 3600,
            },
            creds["private_key"],
            algorithm="RS256",
        )
        body = (
            "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer"
            f"&assertion={assertion}"
        ).encode()
        req = urllib.request.Request(
            _TOKEN_URL, data=body,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
        with urllib.request.urlopen(req, timeout=10) as res:  # noqa: S310 - fixed https URL
            data = json.loads(res.read().decode())
        _access["token"] = data["access_token"]
        _access["expires"] = time.time() + int(data.get("expires_in", 3600)) - 300
        return str(_access["token"])


def _send_one(creds: dict, token: str, title: str, body: str, kind: str) -> bool:
    """Send to one device. Returns False when the token is no longer valid."""
    url = (
        "https://fcm.googleapis.com/v1/projects/"
        f"{creds['project_id']}/messages:send"
    )
    message = {
        "message": {
            "token": token,
            "notification": {"title": title, "body": body},
            "data": {"kind": kind},
            "android": {"priority": "high", "notification": {"channel_id": "events"}},
        }
    }
    req = urllib.request.Request(  # noqa: S310 - fixed https FCM endpoint
        url,
        data=json.dumps(message).encode(),
        headers={
            "Authorization": f"Bearer {_access_token(creds)}",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=10):  # noqa: S310 - fixed https URL
            return True
    except urllib.error.HTTPError as exc:
        # 404 UNREGISTERED / 400 INVALID_ARGUMENT: app uninstalled or token stale.
        if exc.code in (400, 404):
            return False
        log.warning("FCM send failed with HTTP %s", exc.code)
        return True
    except (urllib.error.URLError, TimeoutError):
        log.warning("FCM unreachable")
        return True


def notify_user(db: Session, user_id: str, kind: str, body: str | None = None) -> int:
    """Push `kind` to all of a user's devices. Returns how many were sent.

    Never raises: a push problem must not fail the action that caused it.
    """
    title, default_body = MESSAGES.get(kind, ("Tijori", "Something new in Tijori"))
    text = body or default_body
    try:
        tokens = db.scalars(select(PushToken).where(PushToken.user_id == user_id)).all()
        if not tokens:
            return 0
        creds = _credentials()
        if creds is None:
            if get_settings().environment == "development":
                print(f"[DEV ONLY] Push to {len(tokens)} device(s): {text}", flush=True)  # noqa: T201
            return 0
        sent = 0
        for t in tokens:
            if _send_one(creds, t.token, title, text, kind):
                sent += 1
            else:
                db.delete(t)
        db.commit()
        return sent
    except Exception:  # noqa: BLE001 - never let push break the caller
        log.exception("push failed")
        db.rollback()
        return 0
