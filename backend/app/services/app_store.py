"""Apple in-app purchase: checking App Store subscriptions (ADR-018 phase 5).

The server never trusts the app's or a notification's word about a purchase.
Everything Apple signs (transactions, renewal info, notifications) is
verified back to Apple's root certificate with Apple's official
``app-store-server-library``; the subscription's current state is then
fetched from the App Store Server API.

Configure with TIJORI_APPLE_IAP=on, TIJORI_APPLE_APP_ID, TIJORI_APPLE_ISSUER_ID,
TIJORI_APPLE_KEY_ID and TIJORI_APPLE_PRIVATE_KEY (a secret). Tests replace
``client.api_statuses`` and ``client.api_notification_history`` and use their
own root certificate; the signature checks themselves always run.
"""
from __future__ import annotations

import hashlib
import hmac
import logging
import threading
import uuid
from dataclasses import dataclass
from pathlib import Path

from appstoreserverlibrary.api_client import APIException, AppStoreServerAPIClient
from appstoreserverlibrary.models.Environment import Environment
from appstoreserverlibrary.models.InAppOwnershipType import InAppOwnershipType
from appstoreserverlibrary.models.NotificationHistoryRequest import NotificationHistoryRequest
from appstoreserverlibrary.models.Status import Status
from appstoreserverlibrary.signed_data_verifier import (
    SignedDataVerifier,
    VerificationException,
    VerificationStatus,
)

from app.core.config import get_settings

log = logging.getLogger("tijori.apple")

_DEFAULT_ROOT = Path(__file__).resolve().parent.parent / "certs" / "AppleRootCA-G3.cer"

# Apple's statuses in which the subscriber has the plan. In billing retry
# (Apple couldn't charge and no grace period is left) the plan pauses, like
# Play's account hold.
ENTITLED = {"ACTIVE", "BILLING_GRACE_PERIOD"}
# Statuses that can't come back by themselves (for the deletion job).
FINAL = {"EXPIRED", "REVOKED"}

PRODUCTION = "Production"
SANDBOX = "Sandbox"


class AppleError(Exception):
    """Apple couldn't be asked, or refused. The caller retries later."""


class AppleNotConfigured(AppleError):
    pass


class AppleRefused(Exception):
    """The signed data isn't Apple's, or isn't for this app."""


def enabled() -> bool:
    return get_settings().apple_iap.strip().lower() == "on"


def account_token(user_id: str) -> str:
    """The appAccountToken the app gives Apple with a purchase: a UUID made
    from an HMAC of the account id, not the id or email. Apple returns it
    with every transaction, so a purchase counts only for this account."""
    key = get_settings().jwt_secret.encode()
    digest = hmac.new(key, f"apple-account:{user_id}".encode(), hashlib.sha256).digest()
    return str(uuid.UUID(bytes=digest[:16], version=4))


def private_key_pem(key: str) -> bytes:
    """The .p8 key as PEM bytes. Pasted into the AWS console's key/value
    editor, its line breaks can arrive as the text "\\n"; PEM never contains
    a backslash, so turning those back into line breaks is always safe."""
    return key.strip().replace("\\n", "\n").encode()


def purchase_key(original_transaction_id: str, family_shared: bool,
                 app_transaction_id: str | None) -> str:
    """The fingerprint a subscription is stored under. A family member's
    share also includes their own app transaction id, so each member's share
    is told apart from the buyer's and from each other's (to be confirmed in
    Sandbox testing, ADR-018 phase 5)."""
    raw = original_transaction_id
    if family_shared:
        raw = f"family:{original_transaction_id}:{app_transaction_id or ''}"
    return hashlib.sha256(raw.encode()).hexdigest()


def sandbox_allowed(email: str) -> bool:
    raw = get_settings().apple_sandbox_allow.strip()
    if raw == "*":
        return True
    allowed = {e.strip().lower() for e in raw.split(",") if e.strip()}
    return email.strip().lower() in allowed


@dataclass
class Subscription:
    """What Apple says about one subscription right now."""

    original_transaction_id: str
    transaction_id: str
    app_transaction_id: str | None
    product_id: str
    status: str  # ACTIVE, BILLING_GRACE_PERIOD, BILLING_RETRY, EXPIRED, REVOKED
    expires_ms: int | None
    auto_renewing: bool
    revoked: bool
    family_shared: bool
    app_account_token: str | None
    environment: str  # Production | Sandbox


def _env_name(env: Environment | None) -> str:
    return PRODUCTION if env == Environment.PRODUCTION else SANDBOX


class AppStore:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._verifiers: dict[str, SignedDataVerifier] = {}
        self._clients: dict[str, AppStoreServerAPIClient] = {}

    # ---- verifying what Apple signed ----

    def _roots(self) -> list[bytes]:
        files = get_settings().apple_root_cert_files.strip()
        paths = [Path(p.strip()) for p in files.split(",") if p.strip()] or [_DEFAULT_ROOT]
        return [p.read_bytes() for p in paths]

    def _verifier(self, env: str) -> SignedDataVerifier | None:
        """None for Production when the app's Apple ID isn't set."""
        with self._lock:
            if env not in self._verifiers:
                s = get_settings()
                app_id = int(s.apple_app_id) if s.apple_app_id.strip().isdigit() else None
                if env == PRODUCTION and app_id is None:
                    return None
                self._verifiers[env] = SignedDataVerifier(
                    self._roots(), s.apple_online_checks,
                    Environment.PRODUCTION if env == PRODUCTION else Environment.SANDBOX,
                    s.apple_bundle_id, app_id,
                )
            return self._verifiers[env]

    def _decode(self, method: str, signed: str):
        """Verify with Production first, then Sandbox. Returns (payload, env)."""
        for env in (PRODUCTION, SANDBOX):
            verifier = self._verifier(env)
            if verifier is None:
                continue
            try:
                return getattr(verifier, method)(signed), env
            except VerificationException as exc:
                if exc.status == VerificationStatus.INVALID_ENVIRONMENT:
                    continue
                raise AppleRefused(exc.status.name) from None
        raise AppleRefused("INVALID_ENVIRONMENT")

    def transaction(self, signed: str):
        return self._decode("verify_and_decode_signed_transaction", signed)

    def notification(self, signed: str):
        return self._decode("verify_and_decode_notification", signed)

    def _in_env(self, method: str, signed: str, env: str):
        verifier = self._verifier(env)
        if verifier is None:
            raise AppleRefused("INVALID_ENVIRONMENT")
        try:
            return getattr(verifier, method)(signed)
        except VerificationException as exc:
            raise AppleRefused(exc.status.name) from None

    def transaction_in(self, signed: str, env: str):
        """Verify a transaction that must be from [env] (e.g. one inside a
        notification already verified for that environment)."""
        return self._in_env("verify_and_decode_signed_transaction", signed, env)

    # ---- the App Store Server API ----

    def _client(self, env: str) -> AppStoreServerAPIClient:
        with self._lock:
            if env not in self._clients:
                s = get_settings()
                if not (s.apple_issuer_id and s.apple_key_id and s.apple_private_key):
                    raise AppleNotConfigured("Apple in-app purchase isn't set up on this server")
                self._clients[env] = AppStoreServerAPIClient(
                    private_key_pem(s.apple_private_key), s.apple_key_id, s.apple_issuer_id,
                    s.apple_bundle_id,
                    Environment.PRODUCTION if env == PRODUCTION else Environment.SANDBOX,
                )
            return self._clients[env]

    def api_statuses(self, transaction_id: str, env: str) -> list[tuple[str, int | None, str, str]]:
        """(original transaction id, status, signed transaction, signed
        renewal info) for each subscription Apple reports for this customer."""
        try:
            res = self._client(env).get_all_subscription_statuses(transaction_id)
        except AppleError:
            raise
        except APIException as exc:
            raise AppleError(f"Apple answered HTTP {exc.http_status_code}") from None
        except Exception:  # noqa: BLE001 - network errors of any kind
            raise AppleError("Apple can't be reached") from None
        out = []
        for group in res.data or []:
            for item in group.lastTransactions or []:
                out.append((item.originalTransactionId or "", item.rawStatus,
                            item.signedTransactionInfo or "", item.signedRenewalInfo or ""))
        return out

    def api_notification_history(self, env: str, start_ms: int, end_ms: int,
                                 max_pages: int = 25) -> list[str]:
        """Signed notifications Apple sent (or tried to) in this window."""
        client = self._client(env)
        out: list[str] = []
        token = None
        for _ in range(max_pages):
            try:
                res = client.get_notification_history(
                    token, NotificationHistoryRequest(startDate=start_ms, endDate=end_ms))
            except APIException as exc:
                raise AppleError(f"Apple answered HTTP {exc.http_status_code}") from None
            except Exception:  # noqa: BLE001
                raise AppleError("Apple can't be reached") from None
            out += [i.signedPayload for i in res.notificationHistory or [] if i.signedPayload]
            if not res.hasMore or not res.paginationToken:
                break
            token = res.paginationToken
        return out

    def subscription(self, tx, env: str) -> Subscription:
        """The current state of the subscription [tx] (an already verified
        transaction) belongs to, as Apple reports it now."""
        for original, raw_status, signed_tx, signed_renewal in self.api_statuses(
                tx.transactionId, env):
            if original != tx.originalTransactionId:
                continue
            latest = self._in_env("verify_and_decode_signed_transaction", signed_tx, env)
            if latest.originalTransactionId != tx.originalTransactionId:
                raise AppleRefused("MISMATCH")
            renewal = (self._in_env("verify_and_decode_renewal_info", signed_renewal, env)
                       if signed_renewal else None)
            status = "REVOKED" if latest.revocationDate else status_name(raw_status)
            return to_subscription(latest, renewal, status, env)
        raise AppleError("Apple didn't report this subscription")


def to_subscription(tx, renewal, status: str, env: str) -> Subscription:
    family = tx.inAppOwnershipType == InAppOwnershipType.FAMILY_SHARED
    return Subscription(
        original_transaction_id=tx.originalTransactionId or "",
        transaction_id=tx.transactionId or "",
        app_transaction_id=tx.appTransactionId,
        product_id=tx.productId or "",
        status=status,
        expires_ms=tx.expiresDate,
        auto_renewing=bool(renewal is not None and renewal.autoRenewStatus is not None
                           and int(renewal.autoRenewStatus) == 1),
        revoked=tx.revocationDate is not None,
        family_shared=family,
        app_account_token=(tx.appAccountToken or "").lower() or None,
        environment=env,
    )


def status_name(raw: int | Status | None) -> str:
    try:
        return Status(int(raw)).name if raw is not None else "EXPIRED"
    except ValueError:
        return "EXPIRED"


client = AppStore()
