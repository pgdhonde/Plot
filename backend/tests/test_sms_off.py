"""SMS switched off (TIJORI_SMS_ENABLED=false) until the SMS template is
DLT-approved: signup is email only, sign-in needs only the email verified,
and recovery is the email code plus a backup code. Also: the visitor's real
address behind a hosting proxy."""
from __future__ import annotations

import os

import pytest
from fastapi import FastAPI, Request
from fastapi.testclient import TestClient
from pydantic import ValidationError

from app.api import auth, recovery
from app.core.config import Settings, get_settings
from app.core.db import get_db
from app.core.proxy import TrustedProxyMiddleware, forwarded_client
from app.core.ratelimit import limiter
from app.models import User
from tests.conftest import make_user
from tests.test_recovery_codes import _make_kit, _verified_user

SIGNUP = {
    "email": "asha@example.com",
    "password": "correct horse battery",
    "display_name": "Asha",
}


@pytest.fixture(autouse=True)
def outbox(monkeypatch):
    sent: dict = {"sms": []}
    monkeypatch.setattr(auth, "send_email_otp", lambda to, otp: sent.__setitem__("email", otp))
    monkeypatch.setattr(auth, "send_sms_otp", lambda to, otp: sent["sms"].append(to))
    monkeypatch.setattr(recovery, "send_email", lambda to, subject, text, html=None: None)
    limiter.reset()
    yield sent
    limiter.reset()


@pytest.fixture
def sms_off(monkeypatch):
    monkeypatch.setattr(get_settings(), "sms_enabled", False)


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _signup(client, outbox, **overrides) -> str:
    r = client.post("/api/v1/auth/signup/start", json={**SIGNUP, **overrides})
    assert r.status_code == 201, r.text
    return r.json()["signup_id"]


def _verify_email(client, sid, otp):
    return client.post("/api/v1/auth/signup/verify-email", json={"signup_id": sid, "otp": otp})


def test_the_app_can_ask_whether_sms_is_on(client, monkeypatch):
    assert client.get("/api/v1/auth/options").json() == {"sms_enabled": True}
    monkeypatch.setattr(get_settings(), "sms_enabled", False)
    assert client.get("/api/v1/auth/options").json() == {"sms_enabled": False}


def test_signup_with_email_only(client, outbox, sms_off):
    r = client.post("/api/v1/auth/signup/start", json=SIGNUP)
    assert r.status_code == 201, r.text
    assert r.json()["mobile"] is None
    sid = r.json()["signup_id"]
    assert outbox["sms"] == []  # nothing sent by SMS

    # There is no mobile step to verify or resend.
    assert client.post("/api/v1/auth/signup/verify-mobile",
                       json={"signup_id": sid, "otp": "123456"}).status_code == 409
    assert client.post("/api/v1/auth/signup/resend",
                       json={"signup_id": sid, "channel": "mobile"}).status_code == 409

    assert client.post("/api/v1/auth/signup/complete",
                       json={"signup_id": sid}).status_code == 400  # email first
    assert _verify_email(client, sid, outbox["email"]).status_code == 200
    done = client.post("/api/v1/auth/signup/complete", json={"signup_id": sid})
    assert done.status_code == 201, done.text

    user = _db(client).query(User).filter_by(email="asha@example.com").one()
    assert user.mobile is None and user.mobile_verified is False and user.email_verified
    login = client.post("/api/v1/auth/login",
                        json={"email": "asha@example.com", "password": SIGNUP["password"]})
    assert login.status_code == 200, login.text


def test_a_mobile_sent_while_sms_is_off_is_ignored(client, outbox, sms_off):
    sid = _signup(client, outbox, mobile="98606 11156")
    _verify_email(client, sid, outbox["email"])
    assert client.post("/api/v1/auth/signup/complete", json={"signup_id": sid}).status_code == 201
    assert _db(client).query(User).filter_by(email="asha@example.com").one().mobile is None
    assert outbox["sms"] == []


def test_signups_without_a_mobile_dont_replace_each_other(client, outbox, sms_off):
    first = _signup(client, outbox, email="one@example.com")
    first_code = outbox["email"]
    _signup(client, outbox, email="two@example.com")
    # The first person's pending signup is still there.
    assert _verify_email(client, first, first_code).status_code == 200


def test_with_sms_on_the_mobile_is_still_required(client, outbox):
    r = client.post("/api/v1/auth/signup/start", json=SIGNUP)
    assert r.status_code == 422


def test_an_account_with_an_unverified_mobile_cant_sign_in(client):
    u = make_user(client, "half@example.com")
    db = _db(client)
    row = db.get(User, u["id"])
    row.mobile, row.mobile_verified = "+919860611156", False
    db.commit()
    r = client.post("/api/v1/auth/login",
                    json={"email": "half@example.com", "password": "password123"})
    assert r.status_code == 403


def _start_recovery(client, u):
    r = client.post("/api/v1/recovery/start", headers=u["headers"])
    assert r.status_code == 200, r.text
    return r.json()


def test_recovery_with_sms_off_is_email_code_plus_backup_code(client, outbox, sms_off):
    u = _verified_user(client, "lost@example.com")  # has a verified mobile
    _make_kit(client, u, os.urandom(32))
    start = _start_recovery(client, u)
    assert start["mobile_hint"] is None and outbox["sms"] == []

    wrong = "000000" if outbox["email"] != "000000" else "111111"
    assert client.post("/api/v1/recovery/verify", headers=u["headers"], json={
        "recovery_id": start["recovery_id"], "email_otp": wrong}).status_code == 400
    r = client.post("/api/v1/recovery/verify", headers=u["headers"], json={
        "recovery_id": start["recovery_id"], "email_otp": outbox["email"]})
    assert r.status_code == 200, r.text
    assert r.json()["recovery_token"]


def test_recovery_with_sms_on_still_needs_the_sms_code(client, outbox):
    u = _verified_user(client, "phone@example.com")
    _make_kit(client, u, os.urandom(32))
    start = _start_recovery(client, u)
    assert start["mobile_hint"] and len(outbox["sms"]) == 1
    # Leaving the SMS code out doesn't skip it.
    r = client.post("/api/v1/recovery/verify", headers=u["headers"], json={
        "recovery_id": start["recovery_id"], "email_otp": outbox["email"]})
    assert r.status_code == 400


def test_recovery_for_an_account_without_a_mobile(client, outbox):
    """Made while SMS was off; SMS is on again: email code plus backup code."""
    u = make_user(client, "nomobile@example.com")
    _make_kit(client, u, os.urandom(32))
    start = _start_recovery(client, u)
    assert start["mobile_hint"] is None and outbox["sms"] == []


def test_recovery_needs_a_verified_email(client, outbox, sms_off):
    u = make_user(client, "unverified@example.com")
    _make_kit(client, u, os.urandom(32))
    db = _db(client)
    db.get(User, u["id"]).email_verified = False
    db.commit()
    assert client.post("/api/v1/recovery/start", headers=u["headers"]).status_code in (403, 409)


SECURE = {
    "environment": "production",
    "jwt_secret": "x" * 48,
    "consent_subject_secret": "c" * 48,
    "cors_origins": "https://tijori-backend.onrender.com",
    "database_url": "postgresql+psycopg://tijori@db/tijori",
    "smtp_username": "otp@example.com",
    "smtp_password": "app-password",
}


def test_production_needs_the_sms_key_only_while_sms_is_on():
    assert Settings(**SECURE, sms_enabled=False).twofactor_api_key == ""
    with pytest.raises(ValidationError, match="TWOFACTOR"):
        Settings(**SECURE, sms_enabled=True)


@pytest.mark.parametrize(("header", "hops", "expected"), [
    ("203.0.113.7", 1, "203.0.113.7"),
    # A made-up entry sent by the visitor is never used.
    ("6.6.6.6, 203.0.113.7", 1, "203.0.113.7"),
    ("6.6.6.6, 203.0.113.7, 10.0.0.2", 2, "203.0.113.7"),
    ("203.0.113.7", 2, None),  # fewer entries than proxies: don't guess
    ("", 1, None),
    ("203.0.113.7", 0, None),
])
def test_the_trusted_forwarded_entry(header, hops, expected):
    assert forwarded_client(header, hops) == expected


def _echo_app(hops: int) -> TestClient:
    app = FastAPI()

    @app.get("/ip")
    def ip(request: Request) -> dict:
        return {"ip": request.client.host}

    app.add_middleware(TrustedProxyMiddleware, hops=hops)
    return TestClient(app)


def test_behind_a_proxy_each_visitor_gets_their_own_address():
    c = _echo_app(1)
    got = c.get("/ip", headers={"X-Forwarded-For": "6.6.6.6, 203.0.113.7"}).json()
    assert got == {"ip": "203.0.113.7"}
    # Without the header, the connection's own address is kept.
    assert c.get("/ip").json() == {"ip": "testclient"}


def test_without_a_proxy_the_header_is_ignored():
    c = TestClient(FastAPI())
    app = c.app

    @app.get("/ip")
    def ip(request: Request) -> dict:
        return {"ip": request.client.host}

    got = c.get("/ip", headers={"X-Forwarded-For": "6.6.6.6"}).json()
    assert got == {"ip": "testclient"}
