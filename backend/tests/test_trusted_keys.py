"""ADR-005 F1 regression: only the key fixed at crypto setup is ever trusted.

Before the fix, the newest active key won, so anyone holding a user's login
token could register their own key and receive what was shared with the user
afterwards. Here an attacker key is planted directly in the database — the
strongest version of that attack — and every lookup must still hand out the
user's real key.
"""
from __future__ import annotations

import base64
import os

from sqlalchemy import select

from app.core.db import get_db
from app.models import AuditEvent, UserKey
from tests.test_family_workflow import _reset_limiter, _step  # noqa: F401
from tests.test_family_workflow import _setup as family_setup
from tests.test_sharing_by_email import _setup as sharing_setup


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _plant_attacker_key(client, user_id: str) -> str:
    """A newer, active key for the user that is not theirs."""
    attacker_public = os.urandom(32)
    db = _db(client)
    db.add(UserKey(
        user_id=user_id,
        version=99,
        alg="X25519+AES-256-GCM",
        public_key=attacker_public,
        wrapped_private_key=os.urandom(48),
        kdf_salt=b"",
        kdf="URK-v2",
        active=True,
    ))
    db.commit()
    return base64.b64encode(attacker_public).decode()


def test_public_key_lookup_ignores_planted_keys(client):
    owner, friend, _ = sharing_setup(client)
    attacker = _plant_attacker_key(client, friend["id"])
    real = base64.b64encode(friend["device"].public).decode()

    got = client.get(f"/api/v1/keys/{friend['id']}/public",
                     headers=owner["headers"]).json()["public_key"]
    assert got == real != attacker


def test_sharing_uses_the_real_key(client):
    owner, friend, rec = sharing_setup(client)
    attacker = _plant_attacker_key(client, friend["id"])
    real = base64.b64encode(friend["device"].public).decode()

    found = client.post(f"/api/v1/records/{rec}/share-recipient",
                        json={"email": "asha.kulkarni@example.com"},
                        headers=owner["headers"])
    assert found.status_code == 200, found.text
    assert found.json()["public_key"] == real != attacker


def test_task_assignment_uses_the_real_key(client):
    owner, helper, _, rec, _ = family_setup(client)
    attacker = _plant_attacker_key(client, helper["id"])
    real = base64.b64encode(helper["device"].public).decode()
    step, _ = _step(client, owner, rec)

    found = client.post(f"/api/v1/activities/{step['id']}/assignee-lookup",
                        json={"email": "rohan.flow@example.com"},
                        headers=owner["headers"])
    assert found.status_code == 200, found.text
    assert found.json()["public_key"] == real != attacker


def test_key_registration_attempts_are_audited(client):
    owner, _, _ = sharing_setup(client)
    r = client.post("/api/v1/keys", json={"public_key": "x"}, headers=owner["headers"])
    assert r.status_code == 410
    events = _db(client).scalars(
        select(AuditEvent).where(AuditEvent.type == "keys.register.rejected")
    ).all()
    assert len(events) == 1


def test_no_setup_means_no_key(client):
    """An account that never ran crypto setup has no trusted key at all."""
    reg = client.post("/api/v1/auth/register",
                      json={"email": "nokey@example.com", "password": "password123"}).json()
    me = client.get("/api/v1/auth/me",
                    headers={"Authorization": f"Bearer {reg['access_token']}"}).json()["id"]
    _plant_attacker_key(client, me)
    owner, _, _ = sharing_setup(client)
    r = client.get(f"/api/v1/keys/{me}/public", headers=owner["headers"])
    assert r.status_code == 404
