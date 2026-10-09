"""Verified signup: codes by SMS (2Factor) and email (SMTP), limits, resend."""
from __future__ import annotations

import io
import json

import pytest

from app.api import auth
from app.core.ratelimit import limiter
from app.services import notifications
from app.services.notifications import DeliveryError

SIGNUP = {
    "email": "Pournima@Example.com",
    "mobile": "98606 11156",
    "password": "correct horse battery",
    "display_name": "Pournima",
}


@pytest.fixture(autouse=True)
def outbox(monkeypatch):
    """Capture codes instead of sending them."""
    sent: dict[str, str] = {}
    monkeypatch.setattr(auth, "send_email_otp", lambda to, otp: sent.__setitem__("email", otp))
    monkeypatch.setattr(auth, "send_sms_otp", lambda to, otp: sent.__setitem__("mobile", otp))
    limiter.reset()
    yield sent
    limiter.reset()


def _start(client, **overrides):
    return client.post("/api/v1/auth/signup/start", json={**SIGNUP, **overrides})


def _verify(client, signup_id, channel, otp):
    return client.post(
        f"/api/v1/auth/signup/verify-{channel}",
        json={"signup_id": signup_id, "otp": otp},
    )


def test_full_signup_requires_both_codes(client, outbox):
    r = _start(client)
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["email"] == "pournima@example.com"
    assert body["mobile"] == "+919860611156"
    sid = body["signup_id"]

    done = client.post("/api/v1/auth/signup/complete", json={"signup_id": sid})
    assert done.status_code == 400  # nothing verified yet

    assert _verify(client, sid, "email", outbox["email"]).json()["email_verified"]
    assert client.post(
        "/api/v1/auth/signup/complete", json={"signup_id": sid}
    ).status_code == 400  # mobile still pending

    assert _verify(client, sid, "mobile", outbox["mobile"]).json()["mobile_verified"]
    done = client.post("/api/v1/auth/signup/complete", json={"signup_id": sid})
    assert done.status_code == 201, done.text
    assert done.json()["access_token"]


def test_wrong_code_is_rejected_and_attempts_are_capped(client, outbox):
    sid = _start(client).json()["signup_id"]
    wrong = "000000" if outbox["mobile"] != "000000" else "111111"
    for _ in range(5):
        assert _verify(client, sid, "mobile", wrong).status_code == 400
    # Even the right code is refused once attempts are used up.
    assert _verify(client, sid, "mobile", outbox["mobile"]).status_code == 429


@pytest.mark.parametrize("mobile", ["+14155550100", "12345", "5860611156"])
def test_only_indian_mobiles_accepted(client, mobile):
    assert _start(client, mobile=mobile).status_code == 422


def test_resend_replaces_code_and_has_cooldown(client, outbox, monkeypatch):
    sid = _start(client).json()["signup_id"]
    first = outbox["mobile"]

    # Right after start: still cooling down.
    r = client.post("/api/v1/auth/signup/resend", json={"signup_id": sid, "channel": "mobile"})
    assert r.status_code == 429

    limiter.reset()  # simulate the 30 s passing
    r = client.post("/api/v1/auth/signup/resend", json={"signup_id": sid, "channel": "mobile"})
    assert r.status_code == 200, r.text
    assert r.json()["resend_after_seconds"] == 30
    second = outbox["mobile"]
    if first != second:
        assert _verify(client, sid, "mobile", first).status_code == 400
    assert _verify(client, sid, "mobile", second).json()["mobile_verified"]

    limiter.reset()
    again = client.post(
        "/api/v1/auth/signup/resend", json={"signup_id": sid, "channel": "mobile"}
    )
    assert again.status_code == 409  # already verified


def test_codes_per_contact_are_capped(client, monkeypatch):
    monkeypatch.setattr(auth.settings, "otp_sends_per_hour_per_contact", 2)
    assert _start(client).status_code == 201
    assert _start(client).status_code == 201
    assert _start(client).status_code == 429


def test_delivery_failure_is_reported_not_hidden(client, monkeypatch):
    def fail(to, otp):
        raise DeliveryError("SMS could not be sent")

    monkeypatch.setattr(auth, "send_sms_otp", fail)
    r = _start(client)
    assert r.status_code == 502
    assert "SMS could not be sent" in r.json()["detail"]


def test_register_shortcut_is_development_only(client, monkeypatch):
    monkeypatch.setattr(auth.settings, "environment", "production")
    r = client.post(
        "/api/v1/auth/register", json={"email": "x@example.com", "password": "password123"}
    )
    assert r.status_code == 404


# =============================================================================
# Providers
# =============================================================================


class _Response(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def test_2factor_request_shape(monkeypatch):
    s = notifications.get_settings()
    monkeypatch.setattr(s, "twofactor_api_key", "KEY123")
    monkeypatch.setattr(s, "twofactor_template", "TijoriOTP")
    seen = {}

    def fake_urlopen(url, timeout):
        seen["url"], seen["timeout"] = url, timeout
        return _Response(json.dumps({"Status": "Success", "Details": "abc"}).encode())

    monkeypatch.setattr(notifications.urllib.request, "urlopen", fake_urlopen)
    notifications.send_sms_otp("+919860611156", "482913")
    assert seen["url"] == "https://2factor.in/API/V1/KEY123/SMS/919860611156/482913/TijoriOTP"
    assert seen["timeout"] == 10


def test_2factor_error_does_not_leak_key(monkeypatch, caplog):
    s = notifications.get_settings()
    monkeypatch.setattr(s, "twofactor_api_key", "SECRETKEY")
    monkeypatch.setattr(
        notifications.urllib.request,
        "urlopen",
        lambda url, timeout: _Response(
            json.dumps({"Status": "Error", "Details": "Invalid Phone Number"}).encode()
        ),
    )
    with pytest.raises(DeliveryError) as err:
        notifications.send_sms_otp("+919860611156", "482913")
    assert "SECRETKEY" not in str(err.value)
    assert "SECRETKEY" not in caplog.text


def test_gmail_smtp_uses_starttls_and_login(monkeypatch):
    s = notifications.get_settings()
    monkeypatch.setattr(s, "smtp_username", "tijori.otp@gmail.com")
    monkeypatch.setattr(s, "smtp_password", "app-password")
    calls = []

    class FakeSMTP:
        def __init__(self, host, port, timeout):
            calls.append(("connect", host, port))

        def __enter__(self):
            return self

        def __exit__(self, *exc):
            return False

        def starttls(self, context):
            calls.append(("starttls",))

        def login(self, user, password):
            calls.append(("login", user))

        def send_message(self, msg):
            calls.append(("send", msg["To"], msg["Subject"]))

    monkeypatch.setattr(notifications.smtplib, "SMTP", FakeSMTP)
    notifications.send_email_otp("pournima@example.com", "482913")
    assert calls == [
        ("connect", "smtp.gmail.com", 587),
        ("starttls",),
        ("login", "tijori.otp@gmail.com"),
        ("send", "pournima@example.com", "482913 is your Tijori verification code"),
    ]


def test_unconfigured_providers_fail_outside_development(monkeypatch):
    s = notifications.get_settings()
    monkeypatch.setattr(s, "environment", "production")
    monkeypatch.setattr(s, "twofactor_api_key", "")
    monkeypatch.setattr(s, "smtp_username", "")
    with pytest.raises(DeliveryError):
        notifications.send_sms_otp("+919860611156", "482913")
    with pytest.raises(DeliveryError):
        notifications.send_email_otp("a@example.com", "482913")
