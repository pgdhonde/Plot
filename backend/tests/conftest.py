"""Test fixtures: a PostgreSQL test database emptied before each test, and a
reference client crypto.

The tests use their own database, named in TIJORI_TEST_DATABASE_URL (from the
environment or backend/.env). Its name must end in "_test": the tests empty
it, so they refuse to run against the real one.
"""
from __future__ import annotations

import base64
import os
from pathlib import Path

import pytest
from dotenv import dotenv_values
from sqlalchemy.engine import make_url

TEST_DATABASE_URL = (
    os.environ.get("TIJORI_TEST_DATABASE_URL")
    or dotenv_values(Path(__file__).parents[1] / ".env").get("TIJORI_TEST_DATABASE_URL")
    or ""
)
if not TEST_DATABASE_URL.startswith("postgresql"):
    pytest.exit("Set TIJORI_TEST_DATABASE_URL to a PostgreSQL test database "
                "(see README, Database)", returncode=4)
if not (make_url(TEST_DATABASE_URL).database or "").endswith("_test"):
    pytest.exit("TIJORI_TEST_DATABASE_URL must name a database ending in _test; "
                "the tests empty it", returncode=4)
# The app reads its database from here when imported below.
os.environ["TIJORI_DATABASE_URL"] = TEST_DATABASE_URL

from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import text  # noqa: E402
from sqlalchemy.orm import sessionmaker  # noqa: E402

from app import models  # noqa: E402, F401  (registers the tables)
from app.core.db import Base, engine, get_db  # noqa: E402
from app.crypto import envelope  # noqa: E402
from app.main import create_app  # noqa: E402


@pytest.fixture(scope="session", autouse=True)
def _tables():
    Base.metadata.drop_all(bind=engine)
    Base.metadata.create_all(bind=engine)
    yield
    engine.dispose()


@pytest.fixture(autouse=True)
def _partner_connection_optional(request, monkeypatch):
    """The real setting requires an accepted connection (ADR-022). Most
    partner tests exercise other rules and deliver without connecting, so
    they turn it off; tests marked `connection_required` keep the real
    default (see test_deliveries / test_partner_slice1)."""
    if request.node.get_closest_marker("connection_required"):
        return
    from app.api import deliveries  # noqa: PLC0415

    monkeypatch.setattr(deliveries.settings, "partner_connection_required", False)


@pytest.fixture(autouse=True)
def _empty_tables(_tables):
    names = ", ".join(t.name for t in Base.metadata.sorted_tables)
    with engine.begin() as conn:
        conn.execute(text(f"TRUNCATE {names} RESTART IDENTITY CASCADE"))


@pytest.fixture
def client():
    TestingSession = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)
    sessions = []

    app = create_app()

    def override_get_db():
        db = TestingSession()
        sessions.append(db)
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db
    # Tables are made once per run (above).
    app.router.on_startup.clear()
    with TestClient(app) as c:
        yield c
    # Some tests borrow a session directly; close them so nothing holds a
    # lock on the tables when the next test empties them.
    for db in sessions:
        db.close()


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
