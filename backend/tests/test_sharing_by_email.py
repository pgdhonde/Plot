"""Sharing by account email: lookup, re-wrap, narrowing, listing, revoke."""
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


def _setup(client):
    owner = make_user(client, "owner.share@example.com")
    friend = make_user(client, "asha.kulkarni@example.com")
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=owner["headers"]
    ).json()["id"]
    fields = [
        owner["device"].encrypt_field("Insurer", "HDFC Ergo"),
        owner["device"].encrypt_field("Policy reference", "POL-123"),
        owner["device"].encrypt_field("Nominee", "Asha"),
    ]
    rec = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "insurance", "title_meta": "Home cover",
              "fields": fields},
        headers=owner["headers"],
    ).json()["id"]
    for email in ("asha.kulkarni@example.com", "nobody@example.com"):
        client.post(
            f"/api/v1/families/{fam}/contacts",
            # A trusted contact: a guest of the family (ADR-003, ADR-011).
            json={"email": email, "name": "Asha", "relation": "trusted"},
            headers=owner["headers"],
        )
    return owner, friend, rec


def _rewrap(client, owner, rec, recipient_public, keys):
    got = client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()
    out = {}
    for f in got["fields"]:
        if f["field_key"] in keys:
            dek = envelope.unwrap_dek(
                owner["device"].private, owner["device"].public,
                base64.b64decode(f["wrapped_dek"]),
            )
            out[f["field_key"]] = base64.b64encode(
                envelope.wrap_dek(recipient_public, dek)
            ).decode()
    return out


def _share(client, owner, rec, email, keys, **extra):
    found = client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": email},
        headers=owner["headers"],
    )
    assert found.status_code == 200, found.text
    public = base64.b64decode(found.json()["public_key"])
    return client.post(
        "/api/v1/shares",
        json={"record_id": rec, "recipient_email": email, "field_scope": keys,
              "recipient_wrapped_deks": _rewrap(client, owner, rec, public, keys), **extra},
        headers=owner["headers"],
    )


def test_share_by_email_and_recipient_reads_only_granted_fields(client):
    owner, friend, rec = _setup(client)
    r = _share(client, owner, rec, "Asha.Kulkarni@example.com", ["Insurer", "Policy reference"])
    assert r.status_code == 201, r.text
    assert r.json()["recipient_email"] == "asha.kulkarni@example.com"

    listed = client.get(f"/api/v1/records/{rec}/shares", headers=owner["headers"]).json()
    assert [s["recipient_email"] for s in listed] == ["asha.kulkarni@example.com"]

    mine = client.get("/api/v1/shares", headers=friend["headers"]).json()
    assert mine[0]["title_meta"] == "Home cover" and mine[0]["record_id"] == rec

    seen = client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).json()
    values = {f["field_key"]: friend["device"].decrypt_field(f) for f in seen["fields"]}
    assert values == {"Insurer": "HDFC Ergo", "Policy reference": "POL-123"}


def test_resharing_narrows_access_without_duplicates(client):
    owner, friend, rec = _setup(client)
    _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer", "Nominee"])
    r = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"])
    assert r.status_code == 201
    assert len(client.get(f"/api/v1/records/{rec}/shares", headers=owner["headers"]).json()) == 1
    seen = client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).json()
    assert [f["field_key"] for f in seen["fields"]] == ["Insurer"]


def test_lookup_errors(client):
    owner, _, rec = _setup(client)
    r = client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": "nobody@example.com"},
        headers=owner["headers"],
    )
    assert r.status_code == 404 and "sign up" in r.json()["detail"]
    r = client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": "owner.share@example.com"},
        headers=owner["headers"],
    )
    assert r.status_code == 422


def test_outsider_cannot_look_up_or_list(client):
    owner, friend, rec = _setup(client)
    assert client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": "owner.share@example.com"},
        headers=friend["headers"],
    ).status_code == 404
    assert client.get(f"/api/v1/records/{rec}/shares", headers=friend["headers"]).status_code == 404


def test_revoke_and_expiry(client):
    owner, friend, rec = _setup(client)
    grant = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"]).json()
    assert client.delete(f"/api/v1/shares/{grant['id']}", headers=owner["headers"]).status_code == 200
    assert client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).status_code == 404
    assert client.get("/api/v1/shares", headers=friend["headers"]).json() == []

    past = _share(
        client, owner, rec, "asha.kulkarni@example.com", ["Insurer"], expires_at="2000-01-01"
    )
    assert past.status_code == 422
