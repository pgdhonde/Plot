"""ADR-007 Part 2: the account signing key and the signed device list."""
from __future__ import annotations

import base64
import json
import os
import secrets

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import DeviceKey
from tests.conftest import DeviceCrypto, make_user

CONTEXT = b"tijori-device-list-v1\n"


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def _signing_key(client, u) -> Ed25519PrivateKey:
    key = Ed25519PrivateKey.generate()
    public = key.public_key().public_bytes(serialization.Encoding.Raw,
                                           serialization.PublicFormat.Raw)
    r = client.put("/api/v1/crypto/signing-key", headers=u["headers"], json={
        "public_key": _b64(public),
        "encrypted_private_key": _b64(os.urandom(48)),
        "nonce": _b64(os.urandom(12)),
    })
    assert r.status_code == 204, r.text
    return key


def _device(client, u) -> tuple[str, str]:
    d = _db(client).query(DeviceKey).filter_by(user_id=u["id"]).one()
    return d.id, _b64(d.device_public_key)


def _payload(user_id, version, devices) -> str:
    return json.dumps({"v": 1, "user": user_id, "version": version,
                       "devices": [{"id": i, "key": k} for i, k in devices]})


def _put(client, u, key, payload, version):
    return client.put("/api/v1/devices/signed-list", headers=u["headers"], json={
        "version": version, "payload": payload,
        "signature": _b64(key.sign(CONTEXT + payload.encode())),
    })


def test_signing_key_is_set_once_and_listed_in_the_profile(client):
    u = make_user(client, "sign@example.com")
    _signing_key(client, u)
    profile = client.get("/api/v1/crypto/profile", headers=u["headers"]).json()
    assert len(base64.b64decode(profile["signing_public_key"])) == 32
    assert profile["encrypted_signing_private_key"]
    again = client.put("/api/v1/crypto/signing-key", headers=u["headers"], json={
        "public_key": _b64(os.urandom(32)),
        "encrypted_private_key": _b64(os.urandom(48)),
        "nonce": _b64(os.urandom(12)),
    })
    assert again.status_code == 409
    assert client.get("/api/v1/crypto/profile", headers=u["headers"]).json() == profile


def test_a_valid_list_is_stored_version_by_version(client):
    u = make_user(client, "list@example.com")
    key = _signing_key(client, u)
    device = _device(client, u)
    assert client.get("/api/v1/devices/signed-list", headers=u["headers"]).json()["version"] == 0

    v1 = _payload(u["id"], 1, [device])
    assert _put(client, u, key, v1, 1).status_code == 200
    got = client.get("/api/v1/devices/signed-list", headers=u["headers"]).json()
    assert got["version"] == 1 and got["payload"] == v1

    # Replayed, skipped ahead: refused.
    assert _put(client, u, key, v1, 1).status_code == 409
    assert _put(client, u, key, _payload(u["id"], 3, [device]), 3).status_code == 409
    assert _put(client, u, key, _payload(u["id"], 2, [device]), 2).status_code == 200


def test_bad_lists_are_refused(client):
    u = make_user(client, "bad@example.com")
    other = make_user(client, "other@example.com")
    key = _signing_key(client, u)
    device = _device(client, u)

    # Not signed by the account's key.
    stranger = Ed25519PrivateKey.generate()
    assert _put(client, u, stranger, _payload(u["id"], 1, [device]), 1).status_code == 422
    # Changed after signing.
    p = _payload(u["id"], 1, [device])
    r = client.put("/api/v1/devices/signed-list", headers=u["headers"], json={
        "version": 1, "payload": p.replace('"v": 1', '"v": 1 '),
        "signature": _b64(key.sign(CONTEXT + p.encode()))})
    assert r.status_code == 422
    # For another account, naming someone else's or an unknown device, or a wrong key.
    assert _put(client, u, key, _payload(other["id"], 1, [device]), 1).status_code == 422
    assert _put(client, u, key, _payload(u["id"], 1, [_device(client, other)]), 1).status_code == 422
    assert _put(client, u, key, _payload(u["id"], 1, [(secrets.token_hex(16), device[1])]),
                1).status_code == 422
    assert _put(client, u, key, _payload(u["id"], 1, [(device[0], _b64(os.urandom(32)))]),
                1).status_code == 422
    # No signing key yet.
    v = make_user(client, "nokey@example.com")
    assert _put(client, v, key, _payload(v["id"], 1, [_device(client, v)]), 1).status_code == 409


def test_setup_takes_a_phone_made_device_id(client):
    r = client.post("/api/v1/auth/register",
                    json={"email": "ownid@example.com", "password": "password123"})
    headers = {"Authorization": f"Bearer {r.json()['access_token']}"}
    did = secrets.token_hex(16)
    out = client.post("/api/v1/crypto/setup", headers=headers,
                      json={**DeviceCrypto().setup_payload(), "device_id": did})
    assert out.status_code == 201, out.text
    assert out.json()["device_id"] == did
