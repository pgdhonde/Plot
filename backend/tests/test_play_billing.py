"""Google Play subscriptions (ADR-018 phase 2), against a fake Google: the
server checks every purchase with Google, ties it to one account, follows
upgrades, renewals, cancellations and refunds, and sends reminders."""
from __future__ import annotations

import base64
import json
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from app.core.config import get_settings
from app.core.db import get_db
from app.models import AccountPlan, AuditEvent, PlayPurchase, ReminderDispatch, User
from app.services import google_play, plans
from tests.conftest import make_user

ACTIVE = "SUBSCRIPTION_STATE_ACTIVE"


class FakeGoogle:
    def __init__(self):
        self.subs: dict[str, dict] = {}
        self.acknowledged: list[tuple[str, str]] = []
        self.down = False

    def get_subscription(self, token):
        if self.down:
            raise google_play.PlayError("down")
        if token not in self.subs:
            raise google_play.PlayError("HTTP 404")
        return self.subs[token]

    def acknowledge(self, product_id, token):
        self.acknowledged.append((product_id, token))

    def verify_push(self, authorization):
        if authorization != "Bearer google-signed":
            raise PermissionError("bad")


@pytest.fixture
def google(monkeypatch):
    fake = FakeGoogle()
    monkeypatch.setattr(google_play, "client", fake)
    settings = get_settings()
    monkeypatch.setattr(settings, "plans_enforced", True)
    monkeypatch.setattr(settings, "plans_launched_on", "2020-01-01")
    return fake


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _user(client, email="buyer@example.com"):
    u = make_user(client, email)
    db = _db(client)
    u["account_id"] = plans.play_account_id(db.get(User, u["id"]))
    return u


def _sub(u, product="tijori_premium", state=ACTIVE, days=365, renew=True, linked=None,
         ack="ACKNOWLEDGEMENT_STATE_PENDING"):
    expiry = datetime.now(timezone.utc) + timedelta(days=days)
    sub = {
        "subscriptionState": state,
        "acknowledgementState": ack,
        "externalAccountIdentifiers": {"obfuscatedExternalAccountId": u["account_id"]},
        "lineItems": [{
            "productId": product,
            "expiryTime": expiry.isoformat().replace("+00:00", "Z"),
            "autoRenewingPlan": {"autoRenewEnabled": renew},
        }],
    }
    if linked:
        sub["linkedPurchaseToken"] = linked
    return sub


def _verify(client, u, token, product="tijori_premium"):
    return client.post("/api/v1/plan/play/verify",
                       json={"product_id": product, "purchase_token": token},
                       headers=u["headers"])


def _notify(client, token, kind=3, auth="Bearer google-signed", voided=False):
    payload = {"packageName": get_settings().play_package_name}
    if voided:
        payload["voidedPurchaseNotification"] = {"purchaseToken": token}
    else:
        payload["subscriptionNotification"] = {
            "notificationType": kind, "purchaseToken": token, "subscriptionId": "x"}
    body = {"message": {"data": base64.b64encode(json.dumps(payload).encode()).decode()}}
    headers = {"Authorization": auth} if auth else {}
    return client.post("/api/v1/plan/play/notifications", json=body, headers=headers)


def _plan(client, u):
    return client.get("/api/v1/plan", headers=u["headers"]).json()


# ---------------------------------------------------------------------------


def test_a_checked_purchase_sets_the_plan_and_is_acknowledged(client, google):
    u = _user(client)
    google.subs["tok-1-aaaaaaaa"] = _sub(u, "tijori_super_premium")
    r = _verify(client, u, "tok-1-aaaaaaaa", "tijori_super_premium")
    assert r.status_code == 200, r.text
    out = r.json()
    assert (out["plan"], out["state"], out["source"]) == ("super_premium", "active", "play")
    assert out["play_product_id"] == "tijori_super_premium" and out["auto_renewing"] is True
    assert google.acknowledged == [("tijori_super_premium", "tok-1-aaaaaaaa")]
    # Only a fingerprint of the token is kept.
    row = _db(client).scalars(select(PlayPurchase)).one()
    assert row.token_hash == plans.token_hash("tok-1-aaaaaaaa")
    assert "tok-1" not in json.dumps(
        [e.detail for e in _db(client).scalars(select(AuditEvent)).all()])
    # Repeating is safe and doesn't acknowledge twice.
    google.subs["tok-1-aaaaaaaa"]["acknowledgementState"] = "ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED"
    assert _verify(client, u, "tok-1-aaaaaaaa", "tijori_super_premium").status_code == 200
    assert len(google.acknowledged) == 1


def test_a_purchase_counts_only_for_the_account_that_made_it(client, google):
    buyer = _user(client)
    other = _user(client, "other@example.com")
    google.subs["tok-2-aaaaaaaa"] = _sub(buyer)
    # Someone else sending the buyer's token: Google says it's the buyer's.
    r = _verify(client, other, "tok-2-aaaaaaaa")
    assert r.status_code == 409
    assert _verify(client, buyer, "tok-2-aaaaaaaa").status_code == 200
    # And once recorded, it can't move to another account.
    assert _verify(client, other, "tok-2-aaaaaaaa").status_code == 409
    assert _plan(client, other)["state"] == "trial"


def test_wrong_plan_unknown_product_and_fake_tokens(client, google):
    u = _user(client)
    google.subs["tok-3-aaaaaaaa"] = _sub(u, "tijori_base")
    assert _verify(client, u, "tok-3-aaaaaaaa", "tijori_premium").status_code == 422
    assert _verify(client, u, "tok-3-aaaaaaaa", "tijori_gold").status_code == 422
    r = _verify(client, u, "made-up-token-123")
    assert r.status_code == 503  # Google doesn't know it
    assert _plan(client, u)["state"] == "trial"


def test_not_configured_means_no_buying(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "play_credentials_file", "")
    u = make_user(client, "nocfg@example.com")
    r = client.post("/api/v1/plan/play/verify",
                    json={"product_id": "tijori_base", "purchase_token": "tok-4-aaaaaaaa"},
                    headers=u["headers"])
    assert r.status_code == 503 and "isn't available" in r.json()["detail"]


def test_an_upgrade_replaces_the_earlier_subscription(client, google):
    u = _user(client)
    google.subs["tok-base-aaaa"] = _sub(u, "tijori_base")
    _verify(client, u, "tok-base-aaaa", "tijori_base")
    assert _plan(client, u)["plan"] == "base"
    google.subs["tok-prem-aaaa"] = _sub(u, "tijori_premium", linked="tok-base-aaaa")
    out = _verify(client, u, "tok-prem-aaaa").json()
    assert out["plan"] == "premium"
    states = {p.product_id: p.state for p in _db(client).scalars(select(PlayPurchase))}
    assert states == {"tijori_base": "replaced", "tijori_premium": ACTIVE}


def test_notifications_follow_renewal_cancellation_and_refund(client, google):
    u = _user(client)
    google.subs["tok-5-aaaaaaaa"] = _sub(u, days=10)
    _verify(client, u, "tok-5-aaaaaaaa")

    # Renewed: a new expiry a year on.
    google.subs["tok-5-aaaaaaaa"] = _sub(u, days=375, ack="ACKNOWLEDGEMENT_STATE_ACKNOWLEDGED")
    assert _notify(client, "tok-5-aaaaaaaa", kind=2).status_code == 204
    assert _plan(client, u)["ends_at"] > (datetime.now(timezone.utc)
                                          + timedelta(days=370)).isoformat()

    # Cancelled: keeps the plan until it ends, no longer renewing.
    google.subs["tok-5-aaaaaaaa"] = _sub(u, state="SUBSCRIPTION_STATE_CANCELED", days=375,
                                         renew=False)
    _notify(client, "tok-5-aaaaaaaa", kind=3)
    out = _plan(client, u)
    assert (out["plan"], out["auto_renewing"]) == ("premium", False)

    # Refunded: Google says expired; the plan ends now.
    google.subs["tok-5-aaaaaaaa"] = _sub(u, state="SUBSCRIPTION_STATE_EXPIRED", days=-1,
                                         renew=False)
    assert _notify(client, "tok-5-aaaaaaaa", voided=True).status_code == 204
    out = _plan(client, u)
    assert (out["plan"], out["state"], out["source"]) == ("free", "ended", "play")


def test_notifications_are_checked_and_never_trusted(client, google):
    u = _user(client)
    google.subs["tok-6-aaaaaaaa"] = _sub(u)
    _verify(client, u, "tok-6-aaaaaaaa")
    assert _notify(client, "tok-6-aaaaaaaa", auth=None).status_code == 401
    assert _notify(client, "tok-6-aaaaaaaa", auth="Bearer forged").status_code == 401
    # Unknown purchases are ignored (the app sends them when it checks).
    assert _notify(client, "never-seen-token").status_code == 204
    # Google down: 503 so Pub/Sub retries; the plan is untouched.
    google.down = True
    assert _notify(client, "tok-6-aaaaaaaa").status_code == 503
    assert _plan(client, u)["plan"] == "premium"


def test_a_late_renewal_notice_gets_three_days(client, google):
    u = _user(client)
    google.subs["tok-7-aaaaaaaa"] = _sub(u, days=1)
    _verify(client, u, "tok-7-aaaaaaaa")
    db = _db(client)
    user = db.get(User, u["id"])
    expiry = db.get(AccountPlan, u["id"]).ends_at
    expiry = expiry if expiry.tzinfo else expiry.replace(tzinfo=timezone.utc)
    assert plans.account_plan(db, user, at=expiry + timedelta(days=2)).plan == "premium"
    assert plans.account_plan(db, user, at=expiry + timedelta(days=4)).plan == "free"


def test_reminders_before_a_trial_ends(client, google, monkeypatch):
    u = _user(client)
    for category in ("bank", "bank", "bank", "bank", "pets"):
        family = client.get("/api/v1/families", headers=u["headers"]).json()
        fam = family[0]["id"] if family else client.post(
            "/api/v1/families", json={"name_meta": "D"}, headers=u["headers"]).json()["id"]
        client.post("/api/v1/records", json={"family_id": fam, "category": category},
                    headers=u["headers"])
    db = _db(client)
    row = plans.account_plan(db, db.get(User, u["id"]))
    now = datetime.now(timezone.utc)
    row.ends_at = now + timedelta(days=7, hours=1)
    db.commit()

    sent = []
    monkeypatch.setattr("app.services.push.notify_user",
                        lambda db, uid, kind, body=None: sent.append(body))
    monkeypatch.setattr("app.services.notifications.send_email",
                        lambda to, subject, text, html=None: sent.append(text))
    assert plans.send_plan_reminders(_db(client), at=now)["sent"] == 1
    assert "Premium trial ends on" in sent[0]
    assert "2 records in 2 categories" in sent[0] and "permanently deleted" in sent[0]
    # Once a day only.
    assert plans.send_plan_reminders(_db(client), at=now) == {"sent": 0, "skipped": 1}
    assert len(_db(client).scalars(select(ReminderDispatch)).all()) == 1


def test_no_reminders_for_a_subscription_that_renews(client, google, monkeypatch):
    u = _user(client)
    google.subs["tok-8-aaaaaaaa"] = _sub(u, days=7)
    _verify(client, u, "tok-8-aaaaaaaa")
    db = _db(client)
    row = db.get(AccountPlan, u["id"])
    row.ends_at = datetime.now(timezone.utc) + timedelta(days=7, hours=1)
    db.commit()
    monkeypatch.setattr("app.services.push.notify_user", lambda *a, **k: 0)
    monkeypatch.setattr("app.services.notifications.send_email", lambda *a, **k: None)
    assert plans.send_plan_reminders(_db(client))["sent"] == 0


def test_purchases_are_deleted_with_the_account(client, google):
    from app.services.account_deletion import delete_account

    u = _user(client)
    google.subs["tok-9-aaaaaaaa"] = _sub(u)
    _verify(client, u, "tok-9-aaaaaaaa")
    db = _db(client)
    delete_account(db, db.get(User, u["id"]))
    assert _db(client).scalars(select(PlayPurchase)).all() == []
