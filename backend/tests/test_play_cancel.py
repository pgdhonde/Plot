"""Cancelling the Google Play subscription when the account is deleted
(ADR-018 decision 11), against a fake Google."""
from __future__ import annotations

import json
import logging

import pytest
from sqlalchemy import select

from app.core.config import get_settings
from app.core.ratelimit import limiter
from app.models import AuditEvent, User
from app.services import google_play
from tests.test_play_billing import FakeGoogle, _db, _sub, _user, _verify

TOKEN = "tok-cancel-aaaaaaaa"


class CancellingGoogle(FakeGoogle):
    def __init__(self):
        super().__init__()
        self.cancelled: list[tuple[str, str]] = []
        self.cancel_down = False

    def cancel(self, product_id, token):
        if self.cancel_down:
            raise google_play.PlayError("HTTP 500")
        self.cancelled.append((product_id, token))
        line = self.subs[token]["lineItems"][0]
        line["autoRenewingPlan"]["autoRenewEnabled"] = False

    def revoke(self, *_):  # must never be called
        raise AssertionError("revoke called")


@pytest.fixture
def google(monkeypatch):
    limiter.reset()
    fake = CancellingGoogle()
    monkeypatch.setattr(google_play, "client", fake)
    settings = get_settings()
    monkeypatch.setattr(settings, "plans_enforced", True)
    monkeypatch.setattr(settings, "plans_launched_on", "2020-01-01")
    monkeypatch.setattr(settings, "play_cancel_on_delete", "on")
    yield fake
    limiter.reset()


def _buyer(client, google, email="buyer@example.com", token=TOKEN, **sub):
    u = _user(client, email)
    google.subs[token] = _sub(u, **sub)
    assert _verify(client, u, token).status_code == 200
    return u


def _delete(client, u, tokens=(), password="password123", skip=False):
    return client.post("/api/v1/me/delete-account", headers=u["headers"], json={
        "password": password, "confirm": "DELETE",
        "play_tokens": list(tokens), "skip_play_cancel": skip,
    })


def _gone(client, u):
    return _db(client).get(User, u["id"]) is None


def _audit(client):
    return json.dumps([[e.type, e.detail] for e in
                       _db(client).scalars(select(AuditEvent)).all()])


def test_a_renewing_subscription_is_cancelled_then_the_account_deleted(client, google, caplog):
    u = _buyer(client, google)
    caplog.set_level(logging.DEBUG)
    r = _delete(client, u, [TOKEN])
    assert r.status_code == 200, r.text
    assert r.json()["play_cancelled"] == 1
    assert google.cancelled == [("tijori_premium", TOKEN)]
    assert _gone(client, u)
    # The token is never logged or audited.
    assert TOKEN not in caplog.text
    assert TOKEN not in _audit(client)
    assert "plan.play_cancelled_at_deletion" in _audit(client)


def test_someone_elses_token_is_never_cancelled(client, google):
    owner = _buyer(client, google)
    thief = _user(client, "thief@example.com")
    r = _delete(client, thief, [TOKEN])
    assert r.status_code == 200
    assert r.json()["play_cancelled"] == 0
    assert google.cancelled == []
    assert not _gone(client, owner)


def test_google_naming_another_account_is_ignored(client, google):
    u = _buyer(client, google)
    google.subs[TOKEN]["externalAccountIdentifiers"]["obfuscatedExternalAccountId"] = "other"
    assert _delete(client, u, [TOKEN]).json()["play_cancelled"] == 0
    assert google.cancelled == []


def test_a_subscription_that_wont_renew_isnt_cancelled(client, google):
    u = _buyer(client, google, renew=False)
    r = _delete(client, u, [TOKEN])
    assert r.status_code == 200 and r.json()["play_cancelled"] == 0
    assert google.cancelled == []
    assert _gone(client, u)


def test_wrong_password_cancels_nothing(client, google):
    u = _buyer(client, google)
    assert _delete(client, u, [TOKEN], password="wrong-password").status_code == 403
    assert google.cancelled == []
    assert not _gone(client, u)


@pytest.mark.parametrize("where", ["ask", "cancel"])
def test_if_cancelling_fails_nothing_is_deleted(client, google, where):
    u = _buyer(client, google)
    if where == "ask":
        google.down = True
    else:
        google.cancel_down = True
    r = _delete(client, u, [TOKEN])
    assert r.status_code == 409
    assert "couldn't cancel" in r.json()["detail"]
    assert TOKEN not in r.text
    assert not _gone(client, u)
    # Try again once Google answers.
    google.down = google.cancel_down = False
    assert _delete(client, u, [TOKEN]).json()["play_cancelled"] == 1
    assert _gone(client, u)


def test_delete_anyway_skips_cancelling(client, google):
    u = _buyer(client, google)
    google.cancel_down = True
    r = _delete(client, u, [TOKEN], skip=True)
    assert r.status_code == 200 and r.json()["play_cancelled"] == 0
    assert _gone(client, u)
    assert "plan.play_cancel_skipped" in _audit(client)


def test_switched_off_changes_nothing(client, google, monkeypatch):
    for value in ("off", "yes", ""):
        monkeypatch.setattr(get_settings(), "play_cancel_on_delete", value)
        u = _buyer(client, google, f"off-{value or 'blank'}@example.com",
                   token=f"tok-off-{value}-aaaaaaa")
        assert _delete(client, u, [f"tok-off-{value}-aaaaaaa"]).status_code == 200
        assert _gone(client, u)
    assert google.cancelled == []


def test_no_tokens_deletes_as_before(client, google):
    u = _buyer(client, google)
    assert _delete(client, u).status_code == 200
    assert google.cancelled == []
    assert _gone(client, u)


def test_too_many_or_odd_tokens_are_refused_without_echo(client, google):
    u = _buyer(client, google)
    r = _delete(client, u, [f"tok-many-{i}-aaaaaaa" for i in range(6)])
    assert r.status_code == 422 and "tok-many" not in r.text
    r = _delete(client, u, ["short"])
    assert r.status_code == 422 and "short" not in r.text
    assert not _gone(client, u)
