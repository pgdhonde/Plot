"""Google Play Billing: checking subscriptions with Google (ADR-018 phase 2).

The server never trusts the app or a notification's word about a purchase:
it always asks Google (Play Developer API, purchases.subscriptionsv2) for
the subscription's current state.

Configure with TIJORI_PLAY_CREDENTIALS_FILE (the service account with "View
financial data" and "Manage orders and subscriptions" in Play Console) and,
for Google's notifications, TIJORI_PLAY_NOTIFICATIONS_AUDIENCE and
TIJORI_PLAY_NOTIFICATIONS_EMAIL. Tests replace `client`.
"""
from __future__ import annotations

import json
import logging
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

import jwt

from app.core.config import get_settings

log = logging.getLogger("tijori.play")

# Play subscription id -> plan.
PRODUCTS = {
    "tijori_base": "base",
    "tijori_premium": "premium",
    "tijori_super_premium": "super_premium",
}
PRODUCT_FOR_PLAN = {plan: product for product, plan in PRODUCTS.items()}

# Google's states in which the subscriber has the plan. CANCELED means
# auto-renew is off; the plan runs until its expiry.
ENTITLED = {
    "SUBSCRIPTION_STATE_ACTIVE",
    "SUBSCRIPTION_STATE_IN_GRACE_PERIOD",
    "SUBSCRIPTION_STATE_CANCELED",
}

_SCOPE = "https://www.googleapis.com/auth/androidpublisher"
_TOKEN_URL = "https://oauth2.googleapis.com/token"  # noqa: S105 - endpoint, not a secret
_API = "https://androidpublisher.googleapis.com/androidpublisher/v3/applications"
_GOOGLE_CERTS = "https://www.googleapis.com/oauth2/v3/certs"
_GOOGLE_ISSUERS = {"accounts.google.com", "https://accounts.google.com"}


class PlayError(Exception):
    """Google couldn't be asked, or refused. The caller retries later."""


class PlayNotConfigured(PlayError):
    pass


class GooglePlayClient:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._token: str | None = None
        self._expires = 0.0
        self._jwks: jwt.PyJWKClient | None = None

    # ---- Play Developer API ----

    def _credentials(self) -> dict:
        path = get_settings().play_credentials_file
        if not path:
            raise PlayNotConfigured("Google Play billing isn't set up on this server")
        try:
            return json.loads(Path(path).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            log.error("Play credentials can't be read: check TIJORI_PLAY_CREDENTIALS_FILE")
            raise PlayNotConfigured("Google Play billing isn't set up on this server") from None

    def _access_token(self) -> str:
        with self._lock:
            if self._token and time.time() < self._expires:
                return self._token
            creds = self._credentials()
            now = int(time.time())
            assertion = jwt.encode(
                {"iss": creds["client_email"], "scope": _SCOPE, "aud": _TOKEN_URL,
                 "iat": now, "exp": now + 3600},
                creds["private_key"],
                algorithm="RS256",
            )
            body = urllib.parse.urlencode({
                "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                "assertion": assertion,
            }).encode()
            data = self._call(urllib.request.Request(
                _TOKEN_URL, data=body,
                headers={"Content-Type": "application/x-www-form-urlencoded"},
            ))
            self._token = str(data["access_token"])
            self._expires = time.time() + int(data.get("expires_in", 3600)) - 300
            return self._token

    @staticmethod
    def _call(req: urllib.request.Request) -> dict:
        try:
            with urllib.request.urlopen(req, timeout=10) as res:  # noqa: S310 - fixed https URLs
                raw = res.read().decode()
        except urllib.error.HTTPError as exc:
            raise PlayError(f"Google Play answered HTTP {exc.code}") from None
        except (urllib.error.URLError, TimeoutError):
            raise PlayError("Google Play can't be reached") from None
        return json.loads(raw) if raw else {}

    def _url(self, path: str) -> str:
        package = urllib.parse.quote(get_settings().play_package_name, safe="")
        return f"{_API}/{package}/{path}"

    def get_subscription(self, purchase_token: str) -> dict:
        token = urllib.parse.quote(purchase_token, safe="")
        req = urllib.request.Request(  # noqa: S310 - fixed https Play API URL
            self._url(f"purchases/subscriptionsv2/tokens/{token}"),
            headers={"Authorization": f"Bearer {self._access_token()}"},
        )
        return self._call(req)

    def acknowledge(self, product_id: str, purchase_token: str) -> None:
        product = urllib.parse.quote(product_id, safe="")
        token = urllib.parse.quote(purchase_token, safe="")
        req = urllib.request.Request(  # noqa: S310 - fixed https Play API URL
            self._url(f"purchases/subscriptions/{product}/tokens/{token}:acknowledge"),
            data=b"{}",
            headers={
                "Authorization": f"Bearer {self._access_token()}",
                "Content-Type": "application/json",
            },
        )
        self._call(req)

    def cancel(self, product_id: str, purchase_token: str) -> None:
        """Stops the subscription renewing; it runs to its expiry. Never a
        revoke or refund (ADR-018 decision 11)."""
        product = urllib.parse.quote(product_id, safe="")
        token = urllib.parse.quote(purchase_token, safe="")
        req = urllib.request.Request(  # noqa: S310 - fixed https Play API URL
            self._url(f"purchases/subscriptions/{product}/tokens/{token}:cancel"),
            data=b"",
            method="POST",
            headers={"Authorization": f"Bearer {self._access_token()}"},
        )
        self._call(req)

    # ---- Google's notifications (Pub/Sub push) ----

    def verify_push(self, authorization: str | None) -> None:
        """The request really comes from our Pub/Sub push subscription:
        a Google-signed token for our audience and service account."""
        settings = get_settings()
        audience = settings.play_notifications_audience
        sender = settings.play_notifications_email
        if not audience or not sender:
            raise PlayNotConfigured("Google Play notifications aren't set up")
        if not authorization or not authorization.startswith("Bearer "):
            raise PermissionError("missing token")
        token = authorization.removeprefix("Bearer ").strip()
        try:
            if self._jwks is None:
                self._jwks = jwt.PyJWKClient(_GOOGLE_CERTS)
            key = self._jwks.get_signing_key_from_jwt(token)
            claims = jwt.decode(token, key.key, algorithms=["RS256"], audience=audience)
        except jwt.PyJWTError as exc:
            raise PermissionError("invalid token") from exc
        if claims.get("iss") not in _GOOGLE_ISSUERS:
            raise PermissionError("wrong issuer")
        if claims.get("email") != sender or claims.get("email_verified") is not True:
            raise PermissionError("wrong sender")


client = GooglePlayClient()
