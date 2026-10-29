"""ADR-008 Part 2: browser devices and 12-hour web sign-ins."""
from __future__ import annotations

import base64
import os
import secrets
import time
from datetime import datetime, timedelta, timezone

import jwt
import pytest

from app.api import linking
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.core.security import decode_token
from app.models import DeviceKey
from tests.conftest import make_user


@pytest.fixture(autouse=True)
def _reset_limiter(monkeypatch):
    monkeypatch.setattr(linking, "send_email", lambda *a, **k: None)
    limiter.reset()
    yield
    limiter.reset()


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _auth(token):
    return {"Authorization": f"Bearer {token}"}


def _login(client, email, kind=None, **extra):
    body = {"email": email, "password": "password123", **extra}
    if kind:
        body["client"] = kind
    r = client.post("/api/v1/auth/login", json=body)
    assert r.status_code == 200, r.text
    return r.json()


def _user(client, email):
    u = make_user(client, email)
    u["email"] = email
    return u


def _phone(client, u):
    d = _db(client).query(DeviceKey).filter_by(user_id=u["id"], kind="app").one()
    return _auth(_login(client, u["email"], device_id=d.id)["access_token"])


SEALED = {"ciphertext": base64.b64encode(os.urandom(48)).decode(),
          "nonce": base64.b64encode(os.urandom(12)).decode(),
          "wrapped_dek": base64.b64encode(os.urandom(93)).decode()}


def _link_browser(client, u, web_headers, kind="browser-temporary"):
    s = client.post("/api/v1/devices/link-sessions", headers=web_headers, json={
        "device_id": secrets.token_hex(16), "device_name": "Chrome on Windows",
        "device_public_key": base64.b64encode(os.urandom(32)).decode(),
        "device_kind": kind}).json()
    client.post(f"/api/v1/devices/link-sessions/{s['session_id']}/approve",
                json={"sealed": SEALED}, headers=_phone(client, u))
    return client.get(f"/api/v1/devices/link-sessions/{s['session_id']}",
                      headers=web_headers).json()


def test_a_web_sign_in_ends_after_12_hours(client):
    u = _user(client, "web12@example.com")
    t = _login(client, u["email"], kind="web")
    access, refresh = decode_token(t["access_token"]), decode_token(t["refresh_token"])
    twelve = time.time() + 12 * 3600
    assert abs(access["sx"] - twelve) < 60 and refresh["sx"] == access["sx"]
    assert refresh["exp"] <= access["sx"]
    # The app's sign-ins don't end this way.
    assert "sx" not in decode_token(_login(client, u["email"])["access_token"])

    # Refreshing keeps the same end.
    again = client.post("/api/v1/auth/token/refresh", json={"refresh_token": t["refresh_token"]})
    assert decode_token(again.json()["access_token"])["sx"] == access["sx"]

    # Past the end: refused, whatever the token's own expiry says.
    settings = get_settings()
    over = jwt.encode({"sub": u["id"], "type": "access", "exp": int(time.time()) + 600,
                       "iat": int(time.time()), "jti": "x", "sx": int(time.time()) - 1},
                      settings.jwt_secret, algorithm=settings.jwt_algorithm)
    r = client.get("/api/v1/auth/me", headers=_auth(over))
    assert r.status_code == 401 and "web sign-in has ended" in r.json()["detail"]


def test_a_linked_browser_keeps_its_kind_and_sign_in_end(client):
    u = _user(client, "browser@example.com")
    web = _login(client, u["email"], kind="web")
    got = _link_browser(client, u, _auth(web["access_token"]))
    assert got["status"] == "approved"
    tokens = decode_token(got["access_token"])
    assert tokens["sx"] == decode_token(web["access_token"])["sx"]
    device = _db(client).get(DeviceKey, got["device_id"])
    assert device.kind == "browser-temporary"
    listed = client.get("/api/v1/devices", headers=_auth(got["access_token"])).json()["devices"]
    assert {d["id"]: d["kind"] for d in listed}[got["device_id"]] == "browser-temporary"


def test_only_the_browser_itself_can_trust_it(client):
    u = _user(client, "trust@example.com")
    web = _login(client, u["email"], kind="web")
    got = _link_browser(client, u, _auth(web["access_token"]))
    browser = _auth(got["access_token"])
    url = f"/api/v1/devices/{got['device_id']}/trust"

    assert client.post(url, headers=_phone(client, u)).status_code == 404
    assert client.post(url, headers=browser).json()["status"] == "trusted"
    assert _db(client).get(DeviceKey, got["device_id"]).kind == "browser"
    assert client.post(url, headers=browser).status_code == 409


def test_a_temporary_browser_is_removed_after_12_hours(client):
    u = _user(client, "temp@example.com")
    web = _login(client, u["email"], kind="web")
    got = _link_browser(client, u, _auth(web["access_token"]))
    db = _db(client)
    db.get(DeviceKey, got["device_id"]).created_at = (
        datetime.now(timezone.utc) - timedelta(hours=12, minutes=1))
    db.commit()
    r = client.get("/api/v1/auth/me", headers=_auth(got["access_token"]))
    assert r.status_code == 401
    row = _db(client).get(DeviceKey, got["device_id"])
    assert row.status == "revoked" and row.wrapped_urk == b""
