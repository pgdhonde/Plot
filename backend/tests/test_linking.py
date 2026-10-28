"""ADR-007 Part 3: linking a device from a trusted one."""
from __future__ import annotations

import base64
import os
import secrets
from datetime import datetime, timedelta, timezone

import pytest

from app.api import linking
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.core.security import decode_token
from app.models import DeviceKey, LinkSession
from tests.conftest import make_user


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


@pytest.fixture
def alerts(monkeypatch):
    sent: list = []
    monkeypatch.setattr(linking, "send_email", lambda to, subject, text, html=None: sent.append(subject))
    return sent


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def _auth(token):
    return {"Authorization": f"Bearer {token}"}


def _trusted(client, u):
    """Tokens tied to the user's first device (the trusted phone)."""
    device = _db(client).query(DeviceKey).filter_by(user_id=u["id"]).one()
    r = client.post("/api/v1/auth/login", json={
        "email": u["email"], "password": "password123", "device_id": device.id})
    return _auth(r.json()["access_token"])


def _start(client, u, device_id=None):
    return client.post("/api/v1/devices/link-sessions", headers=u["headers"], json={
        "device_id": device_id or secrets.token_hex(16),
        "device_name": "Chrome on Windows",
        "device_public_key": _b64(os.urandom(32)),
    })


SEALED = {"ciphertext": _b64(os.urandom(48)), "nonce": _b64(os.urandom(12)),
          "wrapped_dek": _b64(os.urandom(93))}


def _user(client, email):
    u = make_user(client, email)
    u["email"] = email
    return u


def test_link_end_to_end(client, alerts):
    u = _user(client, "link@example.com")
    phone = _trusted(client, u)
    start = _start(client, u)
    assert start.status_code == 201, start.text
    s = start.json()
    assert len(s["code"]) == 9 and s["code"][4] == "-"

    # The phone types the code (lower case and without the dash is fine).
    found = client.get("/api/v1/devices/link-sessions/lookup",
                       params={"code": s["code"].replace("-", "").lower()}, headers=phone)
    assert found.status_code == 200, found.text
    assert found.json()["session_id"] == s["session_id"]

    assert client.get(f"/api/v1/devices/link-sessions/{s['session_id']}",
                      headers=u["headers"]).json()["status"] == "pending"

    r = client.post(f"/api/v1/devices/link-sessions/{s['session_id']}/approve",
                    json={"sealed": SEALED}, headers=phone)
    assert r.status_code == 200, r.text
    device_id = r.json()["device_id"]
    assert alerts == ["New device linked to your Tijori account"]

    # The new device collects its package once, with tokens tied to it.
    got = client.get(f"/api/v1/devices/link-sessions/{s['session_id']}",
                     headers=u["headers"]).json()
    assert got["status"] == "approved" and got["sealed"] == SEALED
    assert decode_token(got["access_token"])["did"] == device_id
    again = client.get(f"/api/v1/devices/link-sessions/{s['session_id']}",
                       headers=u["headers"]).json()
    assert again["status"] == "collected" and again["sealed"] is None
    assert _db(client).get(DeviceKey, device_id).status == "active"
    # Used once only.
    assert client.post(f"/api/v1/devices/link-sessions/{s['session_id']}/approve",
                       json={"sealed": SEALED}, headers=phone).status_code == 409


def test_only_a_trusted_device_can_approve(client, alerts):
    u = _user(client, "untrusted@example.com")
    s = _start(client, u).json()
    # A sign-in that isn't tied to one of the account's devices.
    r = client.post(f"/api/v1/devices/link-sessions/{s['session_id']}/approve",
                    json={"sealed": SEALED}, headers=u["headers"])
    assert r.status_code == 403
    assert alerts == []


def test_an_expired_link_does_nothing(client, alerts):
    u = _user(client, "late@example.com")
    phone = _trusted(client, u)
    s = _start(client, u).json()
    db = _db(client)
    row = db.get(LinkSession, s["session_id"])
    row.expires_at = datetime.now(timezone.utc) - timedelta(seconds=1)
    db.commit()
    assert client.get("/api/v1/devices/link-sessions/lookup", params={"code": s["code"]},
                      headers=phone).status_code == 404
    assert client.post(f"/api/v1/devices/link-sessions/{s['session_id']}/approve",
                       json={"sealed": SEALED}, headers=phone).status_code == 409
    assert client.get(f"/api/v1/devices/link-sessions/{s['session_id']}",
                      headers=u["headers"]).json()["status"] == "expired"


def test_links_are_private_to_the_account(client, alerts):
    u = _user(client, "mine@example.com")
    other = _user(client, "theirs@example.com")
    s = _start(client, u).json()
    theirs = _trusted(client, other)
    assert client.get("/api/v1/devices/link-sessions/lookup", params={"code": s["code"]},
                      headers=theirs).status_code == 404
    assert client.post(f"/api/v1/devices/link-sessions/{s['session_id']}/approve",
                       json={"sealed": SEALED}, headers=theirs).status_code == 404
    assert client.get(f"/api/v1/devices/link-sessions/{s['session_id']}",
                      headers=other["headers"]).status_code == 404


def test_five_device_limit_and_unique_ids(client, alerts):
    u = _user(client, "full@example.com")
    phone = _trusted(client, u)
    db = _db(client)
    for i in range(4):
        db.add(DeviceKey(user_id=u["id"], device_name=f"Phone {i}", device_public_key=os.urandom(32),
                         wrapped_urk=b"x", wrapped_urk_nonce=b"y", status="active"))
    db.commit()
    s = _start(client, u).json()
    r = client.post(f"/api/v1/devices/link-sessions/{s['session_id']}/approve",
                    json={"sealed": SEALED}, headers=phone)
    assert r.status_code == 409 and "5 devices" in r.json()["detail"]
    existing = db.query(DeviceKey).filter_by(user_id=u["id"]).first().id
    assert _start(client, u, device_id=existing).status_code == 409
