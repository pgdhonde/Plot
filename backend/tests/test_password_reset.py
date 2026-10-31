"""Forgot password: a code by email (and SMS while it's on), a new password,
and every other device signed out. Encrypted data is untouched."""
from __future__ import annotations

import pytest

from app.api import password_reset
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import User
from tests.conftest import make_user

START = "/api/v1/auth/password-reset/start"
COMPLETE = "/api/v1/auth/password-reset/complete"


@pytest.fixture(autouse=True)
def outbox(monkeypatch):
    sent: dict = {"codes": [], "sms": [], "mail": []}

    def mail(to, subject, text, html=None):
        sent["mail"].append((to, subject))
        if "reset code is" in text:
            sent["codes"].append(text.split("reset code is ")[1][:6])

    monkeypatch.setattr(password_reset, "send_email", mail)
    monkeypatch.setattr(password_reset, "send_sms_otp",
                        lambda to, code: sent["sms"].append(code))
    limiter.reset()
    yield sent
    limiter.reset()


def _start(client, email):
    r = client.post(START, json={"email": email})
    assert r.status_code == 200, r.text
    return r.json()


def _complete(client, reset_id, code, password="new-password-123", **extra):
    return client.post(COMPLETE, json={
        "reset_id": reset_id, "email_code": code, "new_password": password, **extra})


def _login(client, email, password):
    return client.post("/api/v1/auth/login", json={"email": email, "password": password})


def test_reset_with_the_emailed_code(client, outbox):
    u = make_user(client, "forgot@example.com")
    started = _start(client, "Forgot@Example.com ")
    assert len(outbox["codes"]) == 1
    assert started["needs_sms"] is True  # SMS is on by default in tests

    # No verified mobile on this account, so no SMS code is needed.
    r = _complete(client, started["reset_id"], outbox["codes"][0])
    assert r.status_code == 204, r.text
    assert _login(client, "forgot@example.com", "password123").status_code == 401
    assert _login(client, "forgot@example.com", "new-password-123").status_code == 200

    # Every other device is signed out; told so.
    me = client.get("/api/v1/auth/me", headers=u["headers"])
    assert me.status_code == 401
    assert me.json()["detail"] == "Your password was changed. Please sign in again."
    refresh = client.post("/api/v1/auth/token/refresh",
                          json={"refresh_token": u["tokens"]["refresh_token"]})
    assert refresh.status_code == 401
    # And alerted by email.
    assert ("forgot@example.com", "Your Tijori password was changed") in outbox["mail"]


def test_unknown_email_gets_the_same_answer_and_nothing_is_sent(client, outbox):
    make_user(client, "real@example.com")
    known = _start(client, "real@example.com")
    unknown = _start(client, "nobody@example.com")
    assert set(known) == set(unknown)
    assert known["needs_sms"] == unknown["needs_sms"]
    assert len(outbox["codes"]) == 1  # only the real account got one
    # Any code fails for the unknown email.
    assert _complete(client, unknown["reset_id"], "123456").status_code == 400


def test_wrong_code_then_too_many_tries(client, outbox):
    make_user(client, "tries@example.com")
    started = _start(client, "tries@example.com")
    right = outbox["codes"][0]
    wrong = "000000" if right != "000000" else "111111"
    for _ in range(5):
        assert _complete(client, started["reset_id"], wrong).status_code == 400
    # Even the right code is refused once the tries are used up.
    assert _complete(client, started["reset_id"], right).status_code == 429


def test_a_code_works_once(client, outbox):
    make_user(client, "once@example.com")
    started = _start(client, "once@example.com")
    code = outbox["codes"][0]
    assert _complete(client, started["reset_id"], code).status_code == 204
    again = _complete(client, started["reset_id"], code, password="another-pass-1")
    assert again.status_code == 400


def test_a_tampered_or_expired_ticket_is_refused(client, outbox):
    make_user(client, "exp@example.com")
    started = _start(client, "exp@example.com")
    r = _complete(client, started["reset_id"] + "x", outbox["codes"][0])
    assert r.status_code == 410


def test_with_a_verified_mobile_the_sms_code_is_needed_too(client, outbox):
    u = make_user(client, "sms@example.com")
    db = next(client.app.dependency_overrides[get_db]())
    row = db.get(User, u["id"])
    row.mobile, row.mobile_verified = "+919860611156", True
    db.commit()
    started = _start(client, "sms@example.com")
    assert len(outbox["sms"]) == 1
    email_code, sms_code = outbox["codes"][0], outbox["sms"][0]
    assert _complete(client, started["reset_id"], email_code).status_code == 400
    r = _complete(client, started["reset_id"], email_code, mobile_code=sms_code)
    assert r.status_code == 204, r.text


def test_with_sms_off_no_sms_is_sent(client, outbox, monkeypatch):
    monkeypatch.setattr(get_settings(), "sms_enabled", False)
    u = make_user(client, "nosms@example.com")
    db = next(client.app.dependency_overrides[get_db]())
    row = db.get(User, u["id"])
    row.mobile, row.mobile_verified = "+919860611156", True
    db.commit()
    started = _start(client, "nosms@example.com")
    assert started["needs_sms"] is False and outbox["sms"] == []
    assert _complete(client, started["reset_id"], outbox["codes"][0]).status_code == 204


def test_resending_has_a_cooldown(client, outbox):
    make_user(client, "cool@example.com")
    _start(client, "cool@example.com")
    assert client.post(START, json={"email": "cool@example.com"}).status_code == 429


def test_reset_clears_a_lockout(client, outbox):
    make_user(client, "locked@example.com")
    for _ in range(6):
        _login(client, "locked@example.com", "wrong-password")
    started = _start(client, "locked@example.com")
    assert _complete(client, started["reset_id"], outbox["codes"][0]).status_code == 204
    assert _login(client, "locked@example.com", "new-password-123").status_code == 200


def test_short_password_is_refused(client, outbox):
    make_user(client, "short@example.com")
    started = _start(client, "short@example.com")
    r = _complete(client, started["reset_id"], outbox["codes"][0], password="short")
    assert r.status_code == 422
