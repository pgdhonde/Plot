"""Guided flows authority gate, consent/AI gateway, emergency, audit chain."""
from __future__ import annotations

from tests.conftest import make_user

# Sealed on the device in real use; the server only checks it is present.
SEALED = {"ciphertext": "c2VhbGVk", "nonce": "bm9uY2U=", "wrapped_dek": "a2V5"}


def _family_record(client, u):
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"]
    ).json()["id"]
    rec = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "property"}, headers=u["headers"]
    ).json()["id"]
    return fam, rec


def test_flow_authority_gate(client):
    u = make_user(client, "flow@example.com")
    _, rec = _family_record(client, u)
    flow = client.post(
        "/api/v1/flows", json={"record_id": rec, "variant": "sell"}, headers=u["headers"]
    ).json()["id"]

    # Steps 0 and 1 are allowed without authority.
    for i in (0, 1):
        r = client.post(
            f"/api/v1/flows/{flow}/steps",
            json={"step": i, "status": "Completed", "content": SEALED, "reviewed": True},
            headers=u["headers"],
        )
        assert r.status_code == 200, r.text

    # Step 2 requires recorded authority first.
    r = client.post(
        f"/api/v1/flows/{flow}/steps",
        json={"step": 2, "status": "Completed", "content": SEALED, "reviewed": True},
        headers=u["headers"],
    )
    assert r.status_code == 409

    # Record authority (needs a note), then step 2 succeeds.
    assert client.post(
        f"/api/v1/flows/{flow}/authority",
        json={"authority": True, "content": SEALED},
        headers=u["headers"],
    ).status_code == 200
    r = client.post(
        f"/api/v1/flows/{flow}/steps",
        json={"step": 2, "status": "Completed", "content": SEALED, "reviewed": True},
        headers=u["headers"],
    )
    assert r.status_code == 200


def test_flow_completed_step_requires_review_and_notes(client):
    u = make_user(client, "flow2@example.com")
    _, rec = _family_record(client, u)
    flow = client.post(
        "/api/v1/flows", json={"record_id": rec, "variant": "sell"}, headers=u["headers"]
    ).json()["id"]
    # Missing review flag.
    r = client.post(
        f"/api/v1/flows/{flow}/steps",
        json={"step": 0, "status": "Completed", "content": SEALED, "reviewed": False},
        headers=u["headers"],
    )
    assert r.status_code == 422


def test_ai_gateway_denies_protected_plaintext_without_consent(client):
    u = make_user(client, "ai@example.com")
    r = client.post(
        "/api/v1/ai/invoke",
        json={"purpose": "summary", "classification": "consented",
              "needs_protected_plaintext": True},
        headers=u["headers"],
    )
    assert r.status_code == 403

    # ADR-015: AI processing isn't a consent purpose (yet), so it can't be
    # granted, and protected plaintext stays refused.
    r = client.post(
        "/api/v1/consent", json={"purpose": "summary", "action": "grant"}, headers=u["headers"]
    )
    assert r.status_code == 422
    r = client.post(
        "/api/v1/ai/invoke",
        json={"purpose": "summary", "classification": "consented",
              "needs_protected_plaintext": True},
        headers=u["headers"],
    )
    assert r.status_code == 403


def test_ai_metadata_only_allowed(client):
    u = make_user(client, "ai2@example.com")
    r = client.post(
        "/api/v1/ai/invoke",
        json={"purpose": "counts", "classification": "metadata"},
        headers=u["headers"],
    )
    assert r.status_code == 200


def test_consent_withdraw_revokes(client):
    from app.api.privacy import has_valid_consent
    from app.core.db import SessionLocal

    u = make_user(client, "consent@example.com")
    body = {"purpose": "marketing_email", "notice_version": "privacy-1.0"}
    client.post("/api/v1/consent", json={**body, "action": "granted"}, headers=u["headers"])
    client.post("/api/v1/consent", json={**body, "action": "withdrawn"}, headers=u["headers"])
    with SessionLocal() as db:
        assert not has_valid_consent(db, u["id"], "marketing_email")


def test_erase_removes_keys(client):
    u = make_user(client, "erase@example.com")
    r = client.post("/api/v1/privacy/erase", headers=u["headers"])
    assert r.status_code == 200
    assert r.json()["keys_deleted"] >= 1


def test_audit_chain_intact(client):
    u = make_user(client, "audit@example.com")
    _family_record(client, u)
    r = client.get("/api/v1/audit/verify", headers=u["headers"])
    assert r.status_code == 200
    assert r.json()["intact"] is True


def test_emergency_time_delay_blocks_early_release(client):
    owner = make_user(client, "eowner@example.com")
    recip = make_user(client, "erecip@example.com")
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=owner["headers"]
    ).json()["id"]
    rec = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "emergency"},
        headers=owner["headers"],
    ).json()["id"]
    rule = client.post(
        "/api/v1/emergency/rules",
        json={"record_id": rec, "recipient_user_id": recip["id"],
              "verification": "time-delay", "delay_hours": 24, "field_scope": ["First action"]},
        headers=owner["headers"],
    ).json()["id"]
    req = client.post(
        "/api/v1/emergency/requests", json={"rule_id": rule}, headers=recip["headers"]
    ).json()["id"]
    # Owner approves, but the delay window has not elapsed.
    r = client.post(
        f"/api/v1/emergency/requests/{req}/release", headers=owner["headers"]
    )
    assert r.status_code == 425
