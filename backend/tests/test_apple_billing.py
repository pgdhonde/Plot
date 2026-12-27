"""Apple in-app purchase (ADR-018 phase 5).

Signatures are checked for real by Apple's library, against a test root
certificate made here (with Apple's certificate markers), so forged and
tampered data is refused exactly as in production. Only Apple's network API
(subscription status, notification history) is replaced by a fake.
"""
from __future__ import annotations

import base64
import json
import time
from datetime import datetime, timedelta, timezone

import jwt
import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from sqlalchemy import select

from app.core.config import get_settings
from app.models import AccountPlan, ApplePurchase, AuditEvent, User
from app.services import app_store, apple_notifications, plan_deletion, plans
from app.services.account_deletion import delete_account
from tests.conftest import make_user
from tests.test_play_billing import FakeGoogle, _db
from tests.test_play_billing import _sub as play_sub
from tests.test_play_billing import _user as play_user
from tests.test_play_billing import _verify as play_verify

BUNDLE = "ai.tijori.tijori"
APP_ID = 6700000001
_LEAF_OID = x509.ObjectIdentifier("1.2.840.113635.100.6.11.1")
_INTERMEDIATE_OID = x509.ObjectIdentifier("1.2.840.113635.100.6.2.1")


# ---------------------------------------------------------------------------
# A test certificate chain shaped like Apple's
# ---------------------------------------------------------------------------


def _name(cn):
    return x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)])


def _cert(subject, issuer, key, issuer_key, *, ca, marker=None, path_len=None):
    now = datetime.now(timezone.utc)
    b = (x509.CertificateBuilder()
         .subject_name(_name(subject)).issuer_name(_name(issuer))
         .public_key(key.public_key()).serial_number(x509.random_serial_number())
         .not_valid_before(now - timedelta(days=30)).not_valid_after(now + timedelta(days=365))
         .add_extension(x509.BasicConstraints(ca=ca, path_length=path_len), critical=True)
         .add_extension(x509.KeyUsage(
             digital_signature=not ca, content_commitment=False, key_encipherment=False,
             data_encipherment=False, key_agreement=False, key_cert_sign=ca, crl_sign=ca,
             encipher_only=False, decipher_only=False), critical=True)
         .add_extension(x509.SubjectKeyIdentifier.from_public_key(key.public_key()),
                        critical=False))
    if issuer_key is not key:
        b = b.add_extension(
            x509.AuthorityKeyIdentifier.from_issuer_public_key(issuer_key.public_key()),
            critical=False)
    if marker is not None:
        b = b.add_extension(x509.UnrecognizedExtension(marker, b"\x05\x00"), critical=False)
    return b.sign(issuer_key, hashes.SHA256())


class Chain:
    def __init__(self):
        self.root_key = ec.generate_private_key(ec.SECP256R1())
        self.int_key = ec.generate_private_key(ec.SECP256R1())
        self.leaf_key = ec.generate_private_key(ec.SECP256R1())
        self.root = _cert("Test Root", "Test Root", self.root_key, self.root_key, ca=True)
        self.inter = _cert("Test WWDR", "Test Root", self.int_key, self.root_key, ca=True,
                           marker=_INTERMEDIATE_OID, path_len=0)
        self.leaf = _cert("Test Signing", "Test WWDR", self.leaf_key, self.int_key, ca=False,
                          marker=_LEAF_OID)

    def sign(self, payload: dict) -> str:
        x5c = [base64.b64encode(c.public_bytes(serialization.Encoding.DER)).decode()
               for c in (self.leaf, self.inter, self.root)]
        return jwt.encode(payload, self.leaf_key, algorithm="ES256", headers={"x5c": x5c})


class FakeAppleApi:
    """Apple's subscription status and notification history."""

    def __init__(self, chain: Chain):
        self.chain = chain
        self.subs: dict[str, tuple[int, dict, dict]] = {}
        self.history: list[str] = []
        self.down = False

    def statuses(self, transaction_id, env):
        if self.down:
            raise app_store.AppleError("down")
        return [(orig, status, self.chain.sign(tx), self.chain.sign(renewal))
                for orig, (status, tx, renewal) in self.subs.items()]

    def notification_history(self, env, start_ms, end_ms, max_pages=25):
        return list(self.history) if env == app_store.SANDBOX else []


@pytest.fixture
def apple(monkeypatch, tmp_path):
    chain = Chain()
    root = tmp_path / "root.cer"
    root.write_bytes(chain.root.public_bytes(serialization.Encoding.DER))
    s = get_settings()
    monkeypatch.setattr(s, "apple_iap", "on")
    monkeypatch.setattr(s, "apple_root_cert_files", str(root))
    monkeypatch.setattr(s, "apple_online_checks", False)
    monkeypatch.setattr(s, "apple_app_id", str(APP_ID))
    monkeypatch.setattr(s, "apple_sandbox_allow", "*")
    monkeypatch.setattr(s, "plans_enforced", True)
    monkeypatch.setattr(s, "plans_launched_on", "2020-01-01")
    store = app_store.AppStore()
    fake = FakeAppleApi(chain)
    monkeypatch.setattr(store, "api_statuses", fake.statuses)
    monkeypatch.setattr(store, "api_notification_history", fake.notification_history)
    monkeypatch.setattr(app_store, "client", store)
    return fake


def _ms(days: float) -> int:
    return int((time.time() + days * 86400) * 1000)


def _tx(orig, *, token=None, product="tijori_premium", days=365, env="Sandbox",
        family=False, app_tx="app-tx-1", revoked=False, tx_id=None, bundle=BUNDLE):
    tx = {
        "originalTransactionId": orig, "transactionId": tx_id or f"{orig}-t",
        "bundleId": bundle, "productId": product, "purchaseDate": _ms(-1),
        "expiresDate": _ms(days), "type": "Auto-Renewable Subscription",
        "inAppOwnershipType": "FAMILY_SHARED" if family else "PURCHASED",
        "environment": env, "signedDate": _ms(0), "appTransactionId": app_tx,
    }
    if token:
        tx["appAccountToken"] = token
    if revoked:
        tx["revocationDate"] = _ms(0)
    return tx


def _renewal(orig, *, renew=True, env="Sandbox", product="tijori_premium"):
    return {"originalTransactionId": orig, "autoRenewStatus": 1 if renew else 0,
            "autoRenewProductId": product, "productId": product, "environment": env,
            "signedDate": _ms(0)}


def _put(apple, orig, tx, *, status=1, renew=True):
    apple.subs[orig] = (status, tx, _renewal(orig, renew=renew, env=tx["environment"],
                                             product=tx["productId"]))


def _user(client, email="apple.buyer@example.com"):
    u = make_user(client, email)
    u["token"] = app_store.account_token(u["id"])
    return u


def _verify(client, u, signed):
    return client.post("/api/v1/plan/apple/verify", json={"signed_transaction": signed},
                       headers=u["headers"])


def _notify(client, apple, kind, tx, subtype=None, chain=None):
    payload = {
        "notificationType": kind, "notificationUUID": f"n-{time.time()}", "version": "2.0",
        "signedDate": _ms(0),
        "data": {"bundleId": BUNDLE, "appAppleId": APP_ID, "environment": tx["environment"],
                 "signedTransactionInfo": (chain or apple.chain).sign(tx)},
    }
    if subtype:
        payload["subtype"] = subtype
    return client.post("/api/v1/plan/apple/notifications",
                       json={"signedPayload": (chain or apple.chain).sign(payload)})


def _plan(client, u):
    return client.get("/api/v1/plan", headers=u["headers"]).json()


# ---------------------------------------------------------------------------


def test_a_checked_purchase_sets_the_plan(client, apple):
    u = _user(client)
    tx = _tx("1000001", token=u["token"], product="tijori_super_premium")
    _put(apple, "1000001", tx)
    r = _verify(client, u, apple.chain.sign(tx))
    assert r.status_code == 200, r.text
    out = r.json()
    assert (out["plan"], out["state"], out["source"]) == ("super_premium", "active", "apple")
    assert out["apple_product_id"] == "tijori_super_premium" and out["auto_renewing"] is True
    assert out["apple_family_shared"] is False and out["play_product_id"] is None
    # Only a fingerprint of Apple's id is kept, and never in the audit log.
    row = _db(client).scalars(select(ApplePurchase)).one()
    assert row.key_hash == app_store.purchase_key("1000001", False, None)
    assert "1000001" not in json.dumps(
        [e.detail for e in _db(client).scalars(select(AuditEvent)).all()])
    # Repeating is safe.
    assert _verify(client, u, apple.chain.sign(tx)).status_code == 200
    assert len(_db(client).scalars(select(ApplePurchase)).all()) == 1


def test_a_purchase_counts_only_for_the_account_that_made_it(client, apple):
    buyer = _user(client)
    other = _user(client, "apple.other@example.com")
    tx = _tx("1000002", token=buyer["token"])
    _put(apple, "1000002", tx)
    # Someone else sending the buyer's transaction: the token is the buyer's.
    assert _verify(client, other, apple.chain.sign(tx)).status_code == 409
    assert _verify(client, buyer, apple.chain.sign(tx)).status_code == 200
    # No token at all (bought outside the app): refused.
    bare = _tx("1000003")
    _put(apple, "1000003", bare)
    assert _verify(client, buyer, apple.chain.sign(bare)).status_code == 409
    assert _plan(client, other)["state"] == "trial"


def test_forged_tampered_and_foreign_data_is_refused(client, apple):
    u = _user(client)
    tx = _tx("1000004", token=u["token"])
    _put(apple, "1000004", tx)
    # Signed by someone else's chain, not under the trusted root.
    assert _verify(client, u, Chain().sign(tx)).status_code == 422
    # Apple's signature, but the content changed afterwards.
    head, body, sig = apple.chain.sign(tx).split(".")
    claims = json.loads(base64.urlsafe_b64decode(body + "=="))
    claims["productId"] = "tijori_super_premium"
    forged = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
    assert _verify(client, u, f"{head}.{forged}.{sig}").status_code == 422
    # Another app's purchase.
    other_app = _tx("1000005", token=u["token"], bundle="com.example.other")
    assert _verify(client, u, apple.chain.sign(other_app)).status_code == 422
    # A product we don't sell.
    gold = _tx("1000006", token=u["token"], product="tijori_gold")
    assert _verify(client, u, apple.chain.sign(gold)).status_code == 422
    assert _plan(client, u)["state"] == "trial"


def test_sandbox_purchases_need_the_allow_list(client, apple, monkeypatch):
    monkeypatch.setattr(get_settings(), "apple_sandbox_allow", "reviewer@example.com")
    u = _user(client, "tester@example.com")
    tx = _tx("1000007", token=u["token"])
    _put(apple, "1000007", tx)
    assert _verify(client, u, apple.chain.sign(tx)).status_code == 200
    # Recorded, but gives no plan.
    assert _plan(client, u)["state"] == "trial"
    assert _db(client).scalars(select(ApplePurchase)).one().environment == "Sandbox"
    # On the list: it counts.
    monkeypatch.setattr(get_settings(), "apple_sandbox_allow",
                        "reviewer@example.com, Tester@Example.com")
    assert _verify(client, u, apple.chain.sign(tx)).status_code == 200
    assert _plan(client, u)["plan"] == "premium"


def test_production_purchases_count_for_everyone(client, apple, monkeypatch):
    monkeypatch.setattr(get_settings(), "apple_sandbox_allow", "")
    u = _user(client)
    tx = _tx("1000008", token=u["token"], env="Production")
    _put(apple, "1000008", tx)
    assert _verify(client, u, apple.chain.sign(tx)).status_code == 200
    assert _plan(client, u)["plan"] == "premium"


def test_a_family_share_is_tied_to_one_account_and_ends_when_withdrawn(client, apple):
    buyer = _user(client)
    member = _user(client, "apple.member@example.com")
    stranger = _user(client, "apple.stranger@example.com")
    bought = _tx("2000001", token=buyer["token"], app_tx="app-buyer")
    shared = _tx("2000001", family=True, app_tx="app-member", tx_id="2000001-m")
    _put(apple, "2000001", bought)
    assert _verify(client, buyer, apple.chain.sign(bought)).status_code == 200

    _put(apple, "2000001", shared)
    r = _verify(client, member, apple.chain.sign(shared))
    assert r.status_code == 200, r.text
    assert (r.json()["plan"], r.json()["apple_family_shared"]) == ("premium", True)
    # The same share can't be used by another Tijori account.
    assert _verify(client, stranger, apple.chain.sign(shared)).status_code == 409
    assert len(_db(client).scalars(select(ApplePurchase)).all()) == 2

    # Apple withdraws the share: the member's plan ends; the buyer keeps theirs.
    gone = _tx("2000001", family=True, app_tx="app-member", tx_id="2000001-m", revoked=True)
    assert _notify(client, apple, "REVOKE", gone).status_code == 200
    out = _plan(client, member)
    assert (out["plan"], out["state"], out["source"]) == ("free", "ended", "apple")
    _put(apple, "2000001", bought)
    assert _plan(client, buyer)["plan"] == "premium"


def test_notifications_follow_renewal_cancellation_and_refund(client, apple):
    u = _user(client)
    tx = _tx("3000001", token=u["token"], days=10)
    _put(apple, "3000001", tx)
    _verify(client, u, apple.chain.sign(tx))

    # Renewed: a new expiry a year on.
    _put(apple, "3000001", _tx("3000001", token=u["token"], days=375))
    assert _notify(client, apple, "DID_RENEW", tx).status_code == 200
    assert _plan(client, u)["ends_at"] > (datetime.now(timezone.utc)
                                          + timedelta(days=370)).isoformat()

    # Auto-renew turned off: keeps the plan until it ends.
    _put(apple, "3000001", _tx("3000001", token=u["token"], days=375), renew=False)
    _notify(client, apple, "DID_CHANGE_RENEWAL_STATUS", tx, subtype="AUTO_RENEW_DISABLED")
    out = _plan(client, u)
    assert (out["plan"], out["auto_renewing"]) == ("premium", False)

    # Refunded: Apple reports it revoked; the plan ends now.
    refunded = _tx("3000001", token=u["token"], days=375, revoked=True)
    _put(apple, "3000001", refunded, status=5, renew=False)
    assert _notify(client, apple, "REFUND", refunded).status_code == 200
    out = _plan(client, u)
    assert (out["plan"], out["state"], out["source"]) == ("free", "ended", "apple")


def test_billing_retry_pauses_and_grace_keeps_the_plan(client, apple):
    u = _user(client)
    tx = _tx("3000002", token=u["token"], days=1)
    _put(apple, "3000002", tx)
    _verify(client, u, apple.chain.sign(tx))
    _put(apple, "3000002", tx, status=4)  # Apple's billing grace period
    _notify(client, apple, "DID_FAIL_TO_RENEW", tx, subtype="GRACE_PERIOD")
    assert _plan(client, u)["plan"] == "premium"
    _put(apple, "3000002", tx, status=3)  # billing retry, no grace left
    _notify(client, apple, "GRACE_PERIOD_EXPIRED", tx)
    assert _plan(client, u)["plan"] == "free"


def test_an_upgrade_follows_the_latest_transaction(client, apple):
    u = _user(client)
    tx = _tx("3000003", token=u["token"], product="tijori_base")
    _put(apple, "3000003", tx)
    assert _verify(client, u, apple.chain.sign(tx)).json()["plan"] == "base"
    up = _tx("3000003", token=u["token"], product="tijori_super_premium", tx_id="3000003-u")
    _put(apple, "3000003", up)
    assert _notify(client, apple, "DID_CHANGE_RENEWAL_PREF", up,
                   subtype="UPGRADE").status_code == 200
    out = _plan(client, u)
    assert (out["plan"], out["apple_product_id"]) == ("super_premium", "tijori_super_premium")


def test_notifications_are_checked_and_never_trusted(client, apple):
    u = _user(client)
    tx = _tx("3000004", token=u["token"])
    _put(apple, "3000004", tx)
    _verify(client, u, apple.chain.sign(tx))
    # Not signed under Apple's root: refused.
    assert _notify(client, apple, "REFUND", tx, chain=Chain()).status_code == 401
    assert client.post("/api/v1/plan/apple/notifications",
                       json={"signedPayload": "not-a-jws-at-all-xxxxx"}).status_code == 401
    assert client.post("/api/v1/plan/apple/notifications", json={}).status_code == 400
    # Unknown subscriptions are ignored (the app sends them when it checks).
    assert _notify(client, apple, "SUBSCRIBED", _tx("9999999")).status_code == 200
    # Apple's API down: 503 so Apple retries; the plan is untouched.
    apple.down = True
    assert _notify(client, apple, "DID_RENEW", tx).status_code == 503
    assert _plan(client, u)["plan"] == "premium"


def test_the_switch_and_the_public_flag(client, apple, monkeypatch):
    u = _user(client)
    assert client.get("/api/v1/plan/public").json()["apple_iap"] is True
    monkeypatch.setattr(get_settings(), "apple_iap", "off")
    assert client.get("/api/v1/plan/public").json()["apple_iap"] is False
    tx = _tx("4000001", token=u["token"])
    assert _verify(client, u, apple.chain.sign(tx)).status_code == 404
    assert client.post("/api/v1/plan/apple/notifications",
                       json={"signedPayload": "x" * 30}).status_code == 404
    # Anything but "on" is off.
    monkeypatch.setattr(get_settings(), "apple_iap", "yes")
    assert app_store.enabled() is False


def test_not_configured_means_no_buying(client, apple, monkeypatch):
    store = app_store.AppStore()  # the real API part, with no key set
    monkeypatch.setattr(app_store, "client", store)
    for name in ("apple_issuer_id", "apple_key_id", "apple_private_key"):
        monkeypatch.setattr(get_settings(), name, "")
    u = _user(client)
    tx = _tx("4000002", token=u["token"])
    r = _verify(client, u, apple.chain.sign(tx))
    assert r.status_code == 503 and "isn't available" in r.json()["detail"]


def test_the_private_key_works_with_line_breaks_or_escaped_ones(monkeypatch):
    pem = ec.generate_private_key(ec.SECP256R1()).private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption()).decode()
    escaped = pem.strip().replace("\n", "\\n")  # as typed in the AWS console
    assert "\n" not in escaped
    for key in (pem, escaped, f"  {pem}\n"):
        assert app_store.private_key_pem(key) == pem.strip().encode()
        for name, value in (("apple_issuer_id", "issuer"), ("apple_key_id", "KEY123"),
                            ("apple_private_key", key)):
            monkeypatch.setattr(get_settings(), name, value)
        assert app_store.AppStore()._client(app_store.SANDBOX)  # Apple's library loads it


def test_play_and_apple_together_give_the_better_plan(client, apple, monkeypatch):
    from app.services import google_play

    google = FakeGoogle()
    monkeypatch.setattr(google_play, "client", google)
    u = play_user(client, "both@example.com")
    u["token"] = app_store.account_token(u["id"])
    google.subs["tok-both-aaaa"] = play_sub(u, "tijori_base")
    play_verify(client, u, "tok-both-aaaa", "tijori_base")
    tx = _tx("5000001", token=u["token"], product="tijori_premium")
    _put(apple, "5000001", tx)
    out = _verify(client, u, apple.chain.sign(tx)).json()
    assert (out["plan"], out["source"]) == ("premium", "apple")


def test_the_daily_catch_up_replays_missed_notifications(client, apple):
    u = _user(client)
    tx = _tx("6000001", token=u["token"], days=10)
    _put(apple, "6000001", tx)
    _verify(client, u, apple.chain.sign(tx))
    # A renewal whose notification never reached us.
    _put(apple, "6000001", _tx("6000001", token=u["token"], days=375))
    note = {"notificationType": "DID_RENEW", "notificationUUID": "n-missed",
            "version": "2.0", "signedDate": _ms(0),
            "data": {"bundleId": BUNDLE, "appAppleId": APP_ID, "environment": "Sandbox",
                     "signedTransactionInfo": apple.chain.sign(tx)}}
    apple.history = [apple.chain.sign(note), Chain().sign(note)]
    out = apple_notifications.catch_up(_db(client))
    assert out == {"applied": 1, "skipped": 0, "failed": 1}
    assert _plan(client, u)["ends_at"] > (datetime.now(timezone.utc)
                                          + timedelta(days=370)).isoformat()


def test_the_deletion_job_waits_for_apple_to_be_final(client, apple):
    u = _user(client)
    tx = _tx("7000001", token=u["token"])
    _put(apple, "7000001", tx)
    _verify(client, u, apple.chain.sign(tx))
    db = _db(client)
    user = db.get(User, u["id"])
    assert plan_deletion._apple_settled(db, user) is False
    row = db.scalars(select(ApplePurchase)).one()
    row.state = "EXPIRED"
    db.commit()
    assert plan_deletion._apple_settled(_db(client), user) is True


def test_purchases_are_deleted_with_the_account(client, apple):
    u = _user(client)
    tx = _tx("8000001", token=u["token"])
    _put(apple, "8000001", tx)
    _verify(client, u, apple.chain.sign(tx))
    db = _db(client)
    delete_account(db, db.get(User, u["id"]))
    assert _db(client).scalars(select(ApplePurchase)).all() == []
    assert _db(client).get(AccountPlan, u["id"]) is None


def test_the_account_token_is_a_stable_uuid_not_the_id(client):
    token = app_store.account_token("user-123")
    assert token == app_store.account_token("user-123")
    assert token != app_store.account_token("user-124")
    assert "user-123" not in token and len(token) == 36 and token[14] == "4"
    assert plans.STORE_SOURCES == ("play", "apple")
