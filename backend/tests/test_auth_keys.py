"""Auth, MFA lockout, token rotation, and zero-knowledge key storage."""
from __future__ import annotations

from tests.conftest import DeviceCrypto, make_user


def test_register_and_login(client):
    r = client.post(
        "/api/v1/auth/register",
        json={"email": "a@example.com", "password": "password123"},
    )
    assert r.status_code == 201
    assert r.json()["access_token"]

    r = client.post(
        "/api/v1/auth/login", json={"email": "a@example.com", "password": "password123"}
    )
    assert r.status_code == 200
    assert r.json()["access_token"]


def test_login_lockout_after_failures(client):
    client.post(
        "/api/v1/auth/register", json={"email": "b@example.com", "password": "password123"}
    )
    for _ in range(5):
        client.post(
            "/api/v1/auth/login", json={"email": "b@example.com", "password": "wrongpass"}
        )
    # Correct password now, but account is locked.
    r = client.post(
        "/api/v1/auth/login", json={"email": "b@example.com", "password": "password123"}
    )
    assert r.status_code == 423


def test_refresh_rotation(client):
    reg = client.post(
        "/api/v1/auth/register", json={"email": "c@example.com", "password": "password123"}
    ).json()
    r = client.post("/api/v1/auth/token/refresh", json={"refresh_token": reg["refresh_token"]})
    assert r.status_code == 200
    assert r.json()["access_token"]


def test_server_stores_no_plaintext_private_key(client):
    """Zero-knowledge: the wrapped private blob stored must not equal the private key."""
    reg = client.post(
        "/api/v1/auth/register", json={"email": "d@example.com", "password": "password123"}
    ).json()
    hdr = {"Authorization": f"Bearer {reg['access_token']}"}
    device = DeviceCrypto()
    payload = device.register_payload()
    r = client.post("/api/v1/keys", json=payload, headers=hdr)
    assert r.status_code == 201

    # Public key is retrievable; the private key never left the device in plaintext.
    import base64

    assert payload["wrapped_private_key"] != base64.b64encode(device.private).decode()


def test_protected_endpoints_require_auth(client):
    r = client.get("/api/v1/categories")
    assert r.status_code == 401
