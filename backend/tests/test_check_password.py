"""ADR-009: unlocking the app checks the password with the server."""
from __future__ import annotations

import pytest
from sqlalchemy import select

from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import AuditEvent
from tests.conftest import make_user

URL = "/api/v1/auth/check-password"


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def test_right_and_wrong_password(client):
    u = make_user(client, "lock@example.com")
    r = client.post(URL, headers=u["headers"], json={"password": "password123"})
    assert r.status_code == 204
    # No new tokens: nothing in the body.
    assert r.content == b""

    r = client.post(URL, headers=u["headers"], json={"password": "nope"})
    assert r.status_code == 403
    db = next(client.app.dependency_overrides[get_db]())
    wrong = db.scalars(select(AuditEvent).where(
        AuditEvent.actor_user_id == u["id"],
        AuditEvent.type == "auth.check_password.wrong")).all()
    assert len(wrong) == 1


def test_needs_a_session(client):
    assert client.post(URL, json={"password": "password123"}).status_code == 401


def test_tries_are_limited(client):
    u = make_user(client, "guess@example.com")
    codes = [client.post(URL, headers=u["headers"], json={"password": f"x{i}"}).status_code
             for i in range(11)]
    assert codes[:10] == [403] * 10 and codes[10] == 429
    # Even the right password waits.
    r = client.post(URL, headers=u["headers"], json={"password": "password123"})
    assert r.status_code == 429
