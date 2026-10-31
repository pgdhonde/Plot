"""People: family members and trusted contacts gate who can be shared with."""
from __future__ import annotations

import base64

import pytest

from app.core.ratelimit import limiter
from app.crypto import envelope
from tests.conftest import make_user


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _family(client, u):
    return client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"]
    ).json()["id"]


def _add(client, u, fam, email, relation="family", **extra):
    return client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": email, "relation": relation, **extra},
        headers=u["headers"],
    )


def test_add_list_and_status(client):
    owner = make_user(client, "people.owner@example.com")
    make_user(client, "spouse@example.com")
    fam = _family(client, owner)

    r = _add(client, owner, fam, "Spouse@Example.com", name="Asha", relationship="Spouse")
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "active" and r.json()["email"] == "spouse@example.com"
    assert _add(client, owner, fam, "lawyer@example.com", "trusted").json()["status"] == "pending"

    people = client.get(f"/api/v1/families/{fam}/contacts", headers=owner["headers"]).json()
    assert [(p["email"], p["relation"]) for p in people] == [
        ("spouse@example.com", "family"),
        ("lawyer@example.com", "trusted"),
    ]


def test_rejects_duplicates_self_and_bad_relation(client):
    owner = make_user(client, "dup.owner@example.com")
    fam = _family(client, owner)
    assert _add(client, owner, fam, "a@example.com").status_code == 201
    assert _add(client, owner, fam, "A@example.com").status_code == 409
    assert _add(client, owner, fam, "dup.owner@example.com").status_code == 422
    assert _add(client, owner, fam, "b@example.com", "neighbour").status_code == 422


def test_outsiders_cannot_see_or_change_people(client):
    owner = make_user(client, "p.owner@example.com")
    outsider = make_user(client, "p.out@example.com")
    fam = _family(client, owner)
    cid = _add(client, owner, fam, "x@example.com").json()["id"]
    assert client.get(
        f"/api/v1/families/{fam}/contacts", headers=outsider["headers"]
    ).status_code == 404
    assert _add(client, outsider, fam, "y@example.com").status_code == 404
    assert client.delete(
        f"/api/v1/families/{fam}/contacts/{cid}", headers=outsider["headers"]
    ).status_code == 404


def test_sharing_requires_people_and_removal_revokes(client):
    owner = make_user(client, "s.owner@example.com")
    friend = make_user(client, "s.friend@example.com")
    fam = _family(client, owner)
    field = owner["device"].encrypt_field("Insurer", "HDFC Ergo")
    rec = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "insurance", "fields": [field]},
        headers=owner["headers"],
    ).json()["id"]

    # Not in people yet: refused.
    r = client.post(
        f"/api/v1/records/{rec}/share-recipient",
        json={"email": "s.friend@example.com"}, headers=owner["headers"],
    )
    assert r.status_code == 403

    cid = _add(client, owner, fam, "s.friend@example.com", "trusted").json()["id"]
    found = client.post(
        f"/api/v1/records/{rec}/share-recipient",
        json={"email": "s.friend@example.com"}, headers=owner["headers"],
    ).json()
    got = client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()["fields"][0]
    dek = envelope.unwrap_dek(
        owner["device"].private, owner["device"].public, base64.b64decode(got["wrapped_dek"])
    )
    wrapped = base64.b64encode(
        envelope.wrap_dek(base64.b64decode(found["public_key"]), dek)
    ).decode()
    assert client.post(
        "/api/v1/shares",
        json={"record_id": rec, "recipient_email": "s.friend@example.com",
              "field_scope": ["Insurer"], "recipient_wrapped_deks": {"Insurer": wrapped}},
        headers=owner["headers"],
    ).status_code == 201
    assert client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).status_code == 200

    removed = client.delete(
        f"/api/v1/families/{fam}/contacts/{cid}", headers=owner["headers"]
    ).json()
    assert removed == {"removed": True, "shares_revoked": 1, "records_deleted": 0}
    assert client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).status_code == 404
