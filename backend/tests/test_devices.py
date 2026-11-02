"""ADR-007 Part 1: sign-ins tied to devices, Your devices, removing a device."""
from __future__ import annotations

import base64
import os

import pytest

from app.api import auth
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.core.security import decode_token
from app.models import DeviceKey
from app.services import devices as devices_service
from tests.test_recovery_codes import _enroll, _make_kit, _recover_token, _verified_user


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


@pytest.fixture
def outbox(monkeypatch):
    sent: dict = {"alerts": []}
    monkeypatch.setattr(auth, "send_email_otp", lambda to, otp: sent.__setitem__("email", otp))
    monkeypatch.setattr(auth, "send_sms_otp", lambda to, otp: sent.__setitem__("mobile", otp))
    monkeypatch.setattr("app.api.recovery.send_email", lambda *a, **k: None)
    monkeypatch.setattr(devices_service, "send_email",
                        lambda to, subject, text, html=None: sent["alerts"].append(subject))
    return sent


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _auth(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


def _first_device(client, u) -> str:
    return _db(client).query(DeviceKey).filter_by(user_id=u["id"]).one().id


def _login(client, email, device_id=None, password="password123"):
    r = client.post("/api/v1/auth/login",
                    json={"email": email, "password": password, "device_id": device_id})
    assert r.status_code == 200, r.text
    return r.json()


def _two_devices(client, outbox, email):
    """A user with device A (signup) and device B (recovered with a backup code),
    each with tokens tied to it."""
    u = _verified_user(client, email)
    a = _first_device(client, u)
    codes, _ = _make_kit(client, u, os.urandom(32))
    token = _recover_token(client, u, outbox)
    r = _enroll(client, u, token, codes[0])
    assert r.status_code == 201, r.text
    b = r.json()
    return u, a, b["device_id"], _login(client, email, a), b


def test_tokens_are_tied_to_the_users_own_active_device(client, outbox):
    u = _verified_user(client, "tied@example.com")
    a = _first_device(client, u)
    tokens = _login(client, "tied@example.com", a)
    assert decode_token(tokens["access_token"])["did"] == a
    assert decode_token(tokens["refresh_token"])["did"] == a

    listed = client.get("/api/v1/devices", headers=_auth(tokens["access_token"])).json()
    mine = listed["devices"][0]
    assert mine["id"] == a and mine["this_device"] is True and mine["created_at"]

    # Someone else's device ID is ignored: no device in the token.
    other = _verified_user(client, "other@example.com")
    t = _login(client, "tied@example.com", _first_device(client, other))
    assert "did" not in decode_token(t["access_token"])


def test_crypto_setup_returns_tokens_for_the_new_device(client):
    from tests.conftest import DeviceCrypto
    r = client.post("/api/v1/auth/register",
                    json={"email": "setup@example.com", "password": "password123"})
    headers = _auth(r.json()["access_token"])
    out = client.post("/api/v1/crypto/setup", json=DeviceCrypto().setup_payload(),
                      headers=headers).json()
    assert decode_token(out["access_token"])["did"] == out["device_id"]


def test_removing_a_device_signs_it_out_and_deletes_its_copy(client, outbox):
    u, a, b, a_tokens, b_tokens = _two_devices(client, outbox, "two@example.com")
    a_headers = _auth(a_tokens["access_token"])
    assert client.get("/api/v1/auth/me", headers=_auth(b_tokens["access_token"])).status_code == 200

    wrong = client.post(f"/api/v1/devices/{b}/remove", json={"password": "nope"},
                        headers=a_headers)
    assert wrong.status_code == 403
    own = client.post(f"/api/v1/devices/{a}/remove", json={"password": "password123"},
                      headers=a_headers)
    assert own.status_code == 409

    r = client.post(f"/api/v1/devices/{b}/remove", json={"password": "password123"},
                    headers=a_headers)
    assert r.json() == {"status": "removed", "device_id": b}

    # B is signed out at once, refresh too.
    gone = client.get("/api/v1/auth/me", headers=_auth(b_tokens["access_token"]))
    assert gone.status_code == 401 and "removed" in gone.json()["detail"]
    refresh = client.post("/api/v1/auth/token/refresh",
                          json={"refresh_token": b_tokens["refresh_token"]})
    assert refresh.status_code == 401
    # Signing in "as B" is refused, so B deletes its keys (not signed in untied).
    as_b = client.post("/api/v1/auth/login", json={
        "email": "two@example.com", "password": "password123", "device_id": b})
    assert as_b.status_code == 401 and "removed" in as_b.json()["detail"]

    row = _db(client).get(DeviceKey, b)
    assert row.status == "revoked" and row.wrapped_urk == b"" and row.revoked_at
    assert outbox["alerts"] == ["A device was removed from your Tijori account"]
    # A still works; the list shows B as removed.
    listed = client.get("/api/v1/devices", headers=a_headers).json()["devices"]
    assert {d["id"]: d["status"] for d in listed} == {a: "active", b: "revoked"}
    again = client.post(f"/api/v1/devices/{b}/remove", json={"password": "password123"},
                        headers=a_headers)
    assert again.json()["status"] == "already_removed"


def test_tokens_from_before_the_update_keep_working(client, outbox):
    u, a, b, a_tokens, _ = _two_devices(client, outbox, "old@example.com")
    # make_user's tokens carry no device.
    assert "did" not in decode_token(u["headers"]["Authorization"].split()[1])
    client.post(f"/api/v1/devices/{b}/remove", json={"password": "password123"},
                headers=_auth(a_tokens["access_token"]))
    assert client.get("/api/v1/auth/me", headers=u["headers"]).status_code == 200


def test_a_new_device_needs_a_backup_code(client):
    u = _verified_user(client, "plain@example.com")
    r = client.post("/api/v1/devices/enroll", headers=u["headers"], json={
        "device_name": "Attacker laptop",
        "device_public_key": base64.b64encode(os.urandom(32)).decode(),
        "wrapped_urk": base64.b64encode(os.urandom(80)).decode(),
        "wrapped_urk_nonce": base64.b64encode(os.urandom(12)).decode(),
    })
    assert r.status_code == 403


def test_at_most_five_devices(client, outbox):
    u = _verified_user(client, "five@example.com")
    db = _db(client)
    for i in range(4):
        db.add(DeviceKey(user_id=u["id"], device_name=f"Phone {i}",
                         device_public_key=os.urandom(32), wrapped_urk=b"x",
                         wrapped_urk_nonce=b"y", status="active"))
    db.commit()
    codes, _ = _make_kit(client, u, os.urandom(32))
    token = _recover_token(client, u, outbox)
    r = _enroll(client, u, token, codes[0])
    assert r.status_code == 409 and "5 devices" in r.json()["detail"]


def test_last_used_is_recorded(client, outbox):
    u = _verified_user(client, "seen@example.com")
    a = _first_device(client, u)
    db = _db(client)
    db.get(DeviceKey, a).last_seen_at = None
    db.commit()
    tokens = _login(client, "seen@example.com", a)
    client.get("/api/v1/auth/me", headers=_auth(tokens["access_token"]))
    assert _db(client).get(DeviceKey, a).last_seen_at is not None


def test_the_old_revoke_route_is_gone(client):
    u = _verified_user(client, "revoke@example.com")
    r = client.post(f"/api/v1/devices/{_first_device(client, u)}/revoke", headers=u["headers"])
    assert r.status_code == 410


def test_a_removed_device_cannot_sign_in_again(client, outbox):
    """Signing in with a removed device's ID is refused, so the app deletes its
    keys, instead of being signed in untied and opening its old keys again."""
    u, a, b, a_tokens, _ = _two_devices(client, outbox, "gone@example.com")
    client.post(f"/api/v1/devices/{b}/remove", json={"password": "password123"},
                headers=_auth(a_tokens["access_token"]))

    r = client.post("/api/v1/auth/login", json={
        "email": "gone@example.com", "password": "password123", "device_id": b})
    assert r.status_code == 401
    assert r.json()["detail"] == "This device was removed from your account."
    # Without a device (keys deleted) it may sign in, untied, to link again.
    assert _login(client, "gone@example.com")["access_token"]
    # A device ID of someone else's device is ignored, not an error.
    other = _verified_user(client, "other@example.com")
    assert _login(client, "gone@example.com", _first_device(client, other))
