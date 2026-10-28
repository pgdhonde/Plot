"""Test fixtures: isolated in-memory DB per test and a reference client crypto."""
from __future__ import annotations

import base64
import os

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.db import Base, get_db
from app.crypto import envelope
from app.main import create_app


@pytest.fixture
def client():
    engine = create_engine(
        "sqlite://",
        connect_args={"check_same_thread": False},
        poolclass=StaticPool,
        future=True,
    )
    TestingSession = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)
    Base.metadata.create_all(bind=engine)

    app = create_app()

    def override_get_db():
        db = TestingSession()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db
    # Avoid startup re-creating tables on the real engine.
    app.router.on_startup.clear()
    with TestClient(app) as c:
        yield c


def b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


class DeviceCrypto:
    """Simulates a Flutter device: holds private key, encrypts locally."""

    def __init__(self):
        seed = os.urandom(32)
        self.private, self.public = envelope.derive_keypair(seed)
        self.salt = os.urandom(16)

    def register_payload(self):
        # Server stores only public key + salt + wrapped (opaque) private blob.
        wrapped_private = envelope.wrap_dek(self.public, self.private)
        return {
            "public_key": b64(self.public),
            "version": 1,
            "kdf_salt": b64(self.salt),
            "wrapped_private_key": b64(wrapped_private),
        }

    def setup_payload(self):
        """What the app sends to /crypto/setup. The server checks none of the
        opaque blobs (zero-knowledge); only the account public key matters to
        the tests."""
        return {
            "account_public_key": b64(self.public),
            "encrypted_account_private_key": b64(os.urandom(48)),
            "private_key_nonce": b64(os.urandom(12)),
            "device_name": "test device",
            "device_public_key": b64(os.urandom(32)),
            "device_wrapped_urk": b64(os.urandom(80)),
            "device_wrapped_urk_nonce": b64(os.urandom(12)),
            "recovery_wrapped_urk": b64(os.urandom(48)),
            "recovery_nonce": b64(os.urandom(12)),
            "crypto_version": 2,
        }

    def encrypt_field(self, field_key: str, plaintext: str, recipient_public: bytes | None = None):
        dek = envelope.generate_dek()
        nonce, blob = envelope.aes_like_encrypt(dek, plaintext.encode())
        target = recipient_public if recipient_public is not None else self.public
        wrapped = envelope.wrap_dek(target, dek)
        return {
            "field_key": field_key,
            "ciphertext": b64(blob),
            "nonce": b64(nonce),
            "wrapped_dek": b64(wrapped),
            "key_version": 1,
        }

    def decrypt_field(self, field_out: dict) -> str:
        wrapped = base64.b64decode(field_out["wrapped_dek"])
        dek = envelope.unwrap_dek(self.private, self.public, wrapped)
        nonce = base64.b64decode(field_out["nonce"])
        blob = base64.b64decode(field_out["ciphertext"])
        return envelope.aes_like_decrypt(dek, nonce, blob).decode()


def make_user(client, email: str, password: str = "password123"):
    r = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": password, "display_name": email.split("@")[0]},
    )
    assert r.status_code == 201, r.text
    tokens = r.json()
    device = DeviceCrypto()
    hdr = {"Authorization": f"Bearer {tokens['access_token']}"}
    # Keys are set up exactly like the app does it (POST /keys is retired).
    kr = client.post("/api/v1/crypto/setup", json=device.setup_payload(), headers=hdr)
    assert kr.status_code == 201, kr.text
    uid = client.get("/api/v1/auth/me", headers=hdr).json()["id"]
    return {"tokens": tokens, "device": device, "headers": hdr, "id": uid}
