"""ADR-007 Part 4: People carry the account key to confirm in person, and
the "wants to confirm" push."""
from __future__ import annotations

import base64

import pytest

from app.api import families
from app.core.ratelimit import limiter
from tests.conftest import make_user


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


@pytest.fixture
def pushes(monkeypatch):
    sent: list = []
    monkeypatch.setattr(families, "notify_user", lambda db, user_id, kind: sent.append((user_id, kind)))
    return sent


def _family_with(client, owner, *emails):
    fam = client.post("/api/v1/families", json={"name_meta": "Dhonde"},
                      headers=owner["headers"]).json()["id"]
    ids = []
    for email in emails:
        r = client.post(f"/api/v1/families/{fam}/contacts",
                        json={"email": email, "name": "Asha", "relation": "family"},
                        headers=owner["headers"])
        assert r.status_code in (200, 201), r.text
        ids.append(r.json()["id"])
    return fam, ids


def test_people_on_tijori_carry_their_account_key(client):
    owner = make_user(client, "owner.c@example.com")
    asha = make_user(client, "asha.c@example.com")
    fam, _ = _family_with(client, owner, "asha.c@example.com", "notyet@example.com")
    people = {p["email"]: p for p in client.get(f"/api/v1/families/{fam}/contacts",
                                                 headers=owner["headers"]).json()}
    a = people["asha.c@example.com"]
    assert a["status"] == "active" and a["user_id"] == asha["id"]
    assert a["account_public_key"] == base64.b64encode(asha["device"].public).decode()
    pending = people["notyet@example.com"]
    assert pending["status"] == "pending"
    assert pending["user_id"] == "" and pending["account_public_key"] == ""


def test_asking_someone_to_confirm_sends_them_a_push(client, pushes):
    owner = make_user(client, "owner.p@example.com")
    asha = make_user(client, "asha.p@example.com")
    fam, (asha_id, pending_id) = _family_with(
        client, owner, "asha.p@example.com", "nobody.p@example.com")
    url = f"/api/v1/families/{fam}/contacts/{{}}/confirm-request"

    assert client.post(url.format(asha_id), headers=owner["headers"]).status_code == 204
    assert pushes == [(asha["id"], "confirm_request")]
    assert client.post(url.format(pending_id), headers=owner["headers"]).status_code == 409

    # Not your family: nothing.
    stranger = make_user(client, "stranger.p@example.com")
    assert client.post(url.format(asha_id), headers=stranger["headers"]).status_code in (403, 404)

    for _ in range(4):
        client.post(url.format(asha_id), headers=owner["headers"])
    assert client.post(url.format(asha_id), headers=owner["headers"]).status_code == 429
