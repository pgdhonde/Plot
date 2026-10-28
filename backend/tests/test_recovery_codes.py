"""ADR-006: recovery with backup codes.

The device side is simulated here with the exact construction the app uses:
  code     20 Crockford base32 characters (shown with dashes)
  key      HKDF-SHA256(code, salt="tijori-backup:<user>", info="tijori-backup-code-v1")
  lookup   HKDF-SHA256(code, same salt, info="tijori-backup-code-id-v1"), 16 bytes, hex
  copy     AES-256-GCM(root key), associated data "tijori-v2|backup-code|user:<user>"
"""
from __future__ import annotations

import base64
import os
import secrets

import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from sqlalchemy import select

from app.api import auth, recovery
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import AuditEvent, RecoveryCode, RecoveryPackage, User
from tests.conftest import make_user

ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"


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
    monkeypatch.setattr(recovery, "send_email",
                        lambda to, subject, text, html=None: sent["alerts"].append(subject))
    return sent


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _hkdf(code: str, user_id: str, info: bytes, length: int) -> bytes:
    return HKDF(
        algorithm=hashes.SHA256(), length=length,
        salt=f"tijori-backup:{user_id}".encode(), info=info,
    ).derive(code.encode())


def new_code() -> str:
    raw = "".join(secrets.choice(ALPHABET) for _ in range(20))
    return "-".join(raw[i:i + 4] for i in range(0, 20, 4))


def normalize(code: str) -> str:
    c = code.upper().replace("-", "").replace(" ", "")
    return c.replace("I", "1").replace("L", "1").replace("O", "0")


def lookup_id(code: str, user_id: str) -> str:
    return _hkdf(normalize(code), user_id, b"tijori-backup-code-id-v1", 16).hex()


def lock(code: str, user_id: str, urk: bytes) -> dict:
    key = _hkdf(normalize(code), user_id, b"tijori-backup-code-v1", 32)
    nonce = os.urandom(12)
    aad = f"tijori-v2|backup-code|user:{user_id}".encode()
    return {
        "lookup_id": lookup_id(code, user_id),
        "wrapped_urk": base64.b64encode(AESGCM(key).encrypt(nonce, urk, aad)).decode(),
        "nonce": base64.b64encode(nonce).decode(),
    }


def unlock(code: str, user_id: str, package: dict) -> bytes:
    key = _hkdf(normalize(code), user_id, b"tijori-backup-code-v1", 32)
    aad = f"tijori-v2|backup-code|user:{user_id}".encode()
    return AESGCM(key).decrypt(base64.b64decode(package["nonce"]),
                               base64.b64decode(package["wrapped_urk"]), aad)


def _verified_user(client, email: str):
    u = make_user(client, email)
    db = _db(client)
    row = db.get(User, u["id"])
    row.mobile = "+9198" + "".join(secrets.choice("0123456789") for _ in range(8))
    row.mobile_verified, row.email_verified = True, True
    db.commit()
    return u


def _make_kit(client, u, urk: bytes, password="password123"):
    codes = [new_code() for _ in range(10)]
    r = client.put("/api/v1/crypto/recovery-codes", headers=u["headers"], json={
        "password": password, "codes": [lock(c, u["id"], urk) for c in codes]})
    return codes, r


def _recover_token(client, u, outbox) -> str:
    start = client.post("/api/v1/recovery/start", headers=u["headers"])
    assert start.status_code == 200, start.text
    r = client.post("/api/v1/recovery/verify", headers=u["headers"], json={
        "recovery_id": start.json()["recovery_id"],
        "email_otp": outbox["email"], "mobile_otp": outbox["mobile"]})
    assert r.status_code == 200, r.text
    return r.json()["recovery_token"]


def _enroll(client, u, token, code):
    return client.post("/api/v1/devices/enroll", headers=u["headers"], json={
        "device_name": "New phone",
        "device_public_key": base64.b64encode(os.urandom(32)).decode(),
        "wrapped_urk": base64.b64encode(os.urandom(80)).decode(),
        "wrapped_urk_nonce": base64.b64encode(os.urandom(12)).decode(),
        "recovery_token": token,
        "lookup_id": lookup_id(code, u["id"]),
    })


def test_making_the_kit(client):
    u = _verified_user(client, "kit@example.com")
    urk = os.urandom(32)
    _, wrong = _make_kit(client, u, urk, password="not-my-password")
    assert wrong.status_code == 403

    codes, r = _make_kit(client, u, urk)
    assert r.status_code == 200, r.text
    assert r.json()["unused"] == 10
    status = client.get("/api/v1/crypto/recovery-codes/status", headers=u["headers"]).json()
    assert (status["total"], status["unused"]) == (10, 10)
    db = _db(client)
    # The never-shown signup recovery package is retired.
    assert db.scalars(select(RecoveryPackage).where(RecoveryPackage.user_id == u["id"])).first() is None
    # The server holds no code, in any form.
    stored = db.scalars(select(RecoveryCode).where(RecoveryCode.user_id == u["id"])).all()
    blob = b"".join((c.wrapped_urk or b"") + (c.nonce or b"") + c.lookup_id.encode()
                    for c in stored)
    for code in codes:
        assert normalize(code).encode() not in blob


def test_full_recovery_uses_up_one_code(client, outbox):
    u = _verified_user(client, "lost@example.com")
    urk = os.urandom(32)
    codes, _ = _make_kit(client, u, urk)
    token = _recover_token(client, u, outbox)

    # Typed the way people type: lower case, spaces instead of dashes, an O for 0.
    typed = codes[3].lower().replace("-", " ").replace("0", "o")
    pkg = client.post("/api/v1/recovery/package", headers=u["headers"],
                      json={"recovery_token": token, "lookup_id": lookup_id(typed, u["id"])})
    assert pkg.status_code == 200, pkg.text
    assert unlock(typed, u["id"], pkg.json()) == urk
    assert pkg.json()["account_public_key"] == base64.b64encode(u["device"].public).decode()
    # Alerted as soon as the copy is handed out, before the device enrols.
    assert outbox["alerts"] == ["A backup code was used to open your Tijori account"]

    r = _enroll(client, u, token, codes[3])
    assert r.status_code == 201, r.text
    assert len(outbox["alerts"]) == 1  # not alerted twice
    status = client.get("/api/v1/crypto/recovery-codes/status", headers=u["headers"]).json()
    assert status["unused"] == 9
    # The used code's copy is gone; the code and the token can't be reused.
    used = _db(client).scalars(select(RecoveryCode).where(
        RecoveryCode.lookup_id == lookup_id(codes[3], u["id"]))).one()
    assert used.used_at is not None and used.wrapped_urk is None
    again = client.post("/api/v1/recovery/package", headers=u["headers"],
                        json={"recovery_token": token, "lookup_id": lookup_id(codes[3], u["id"])})
    assert again.status_code == 403  # recovery finished


def test_alerted_even_if_the_device_never_enrols(client, outbox):
    """Someone who opens a copy and stops already has the root key."""
    u = _verified_user(client, "quiet@example.com")
    codes, _ = _make_kit(client, u, os.urandom(32))
    token = _recover_token(client, u, outbox)
    r = client.post("/api/v1/recovery/package", headers=u["headers"],
                    json={"recovery_token": token, "lookup_id": lookup_id(codes[0], u["id"])})
    assert r.status_code == 200
    assert outbox["alerts"] == ["A backup code was used to open your Tijori account"]
    opened = _db(client).scalars(select(AuditEvent).where(
        AuditEvent.actor_user_id == u["id"], AuditEvent.type == "recovery.code.opened")).all()
    assert len(opened) == 1
    # A wrong code alerts nobody.
    client.post("/api/v1/recovery/package", headers=u["headers"],
                json={"recovery_token": token, "lookup_id": os.urandom(16).hex()})
    assert len(outbox["alerts"]) == 1


def test_wrong_or_expired_email_and_sms_codes(client, outbox):
    u = _verified_user(client, "otp@example.com")
    _make_kit(client, u, os.urandom(32))
    start = client.post("/api/v1/recovery/start", headers=u["headers"]).json()
    bad = {"recovery_id": start["recovery_id"], "email_otp": outbox["email"],
           "mobile_otp": "000000" if outbox["mobile"] != "000000" else "111111"}
    for _ in range(5):
        assert client.post("/api/v1/recovery/verify", headers=u["headers"],
                           json=bad).status_code == 400
    good = dict(bad, mobile_otp=outbox["mobile"])
    # Too many tries: even the right codes no longer work.
    assert client.post("/api/v1/recovery/verify", headers=u["headers"],
                       json=good).status_code == 410


def test_a_token_works_only_for_its_own_user(client, outbox):
    a = _verified_user(client, "a@example.com")
    b = _verified_user(client, "b@example.com")
    codes_a, _ = _make_kit(client, a, os.urandom(32))
    _make_kit(client, b, os.urandom(32))
    token_a = _recover_token(client, a, outbox)
    # b can't use a's token, and a can't fetch b's codes.
    r = client.post("/api/v1/recovery/package", headers=b["headers"],
                    json={"recovery_token": token_a, "lookup_id": lookup_id(codes_a[0], a["id"])})
    assert r.status_code == 403
    r = client.post("/api/v1/recovery/package", headers=a["headers"],
                    json={"recovery_token": token_a, "lookup_id": "0" * 32})
    assert r.status_code == 404


def test_guessing_codes_is_rate_limited(client, outbox):
    u = _verified_user(client, "guess@example.com")
    _make_kit(client, u, os.urandom(32))
    token = _recover_token(client, u, outbox)
    results = [
        client.post("/api/v1/recovery/package", headers=u["headers"],
                    json={"recovery_token": token, "lookup_id": os.urandom(16).hex()}).status_code
        for _ in range(6)
    ]
    assert results[:5] == [404] * 5 and results[5] == 429
    misses = _db(client).scalars(select(AuditEvent).where(
        AuditEvent.type == "recovery.code.wrong")).all()
    assert len(misses) == 5


def test_new_codes_kill_old_ones(client, outbox):
    u = _verified_user(client, "renew@example.com")
    urk = os.urandom(32)
    old, _ = _make_kit(client, u, urk)
    new, _ = _make_kit(client, u, urk)
    token = _recover_token(client, u, outbox)
    r = client.post("/api/v1/recovery/package", headers=u["headers"],
                    json={"recovery_token": token, "lookup_id": lookup_id(old[0], u["id"])})
    assert r.status_code == 404
    r = client.post("/api/v1/recovery/package", headers=u["headers"],
                    json={"recovery_token": token, "lookup_id": lookup_id(new[0], u["id"])})
    assert r.status_code == 200 and unlock(new[0], u["id"], r.json()) == urk


def test_recovery_needs_codes_and_a_verified_mobile(client, outbox):
    u = make_user(client, "plain@example.com")  # no kit, mobile not verified
    assert client.post("/api/v1/recovery/start", headers=u["headers"]).status_code == 409
    v = _verified_user(client, "nokit@example.com")
    assert client.post("/api/v1/recovery/start", headers=v["headers"]).status_code == 409
