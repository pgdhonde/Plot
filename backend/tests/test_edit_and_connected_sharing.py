"""Editing shared records and sharing a record's connected information."""
from __future__ import annotations

import pytest

from app.core.ratelimit import limiter
from tests.test_sharing_by_email import _setup, _share


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _readable(client, user, rec) -> dict[str, str]:
    seen = client.get(f"/api/v1/records/{rec}", headers=user["headers"]).json()
    return {
        f["field_key"]: user["device"].decrypt_field(f)
        for f in seen["fields"]
        if f.get("wrapped_dek")
    }


def test_edited_value_needs_rewrap_and_rewrap_restores_access(client):
    owner, friend, rec = _setup(client)
    assert _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"]).status_code == 201

    # The edit gives the value a fresh key: the old grant no longer opens it.
    r = client.post(
        f"/api/v1/records/{rec}/fields",
        json={"fields": [owner["device"].encrypt_field("Insurer", "ICICI Lombard")]},
        headers=owner["headers"],
    )
    assert r.status_code == 200, r.text
    assert "Insurer" not in _readable(client, friend, rec)

    # The app then re-shares the same scope (as AppState.editRecord does).
    r = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"])
    assert r.status_code == 201, r.text
    assert _readable(client, friend, rec) == {"Insurer": "ICICI Lombard"}
    shares = client.get(f"/api/v1/records/{rec}/shares", headers=owner["headers"]).json()
    assert len(shares) == 1  # updated, not duplicated

    # Clearing a shared detail removes it for them too.
    client.post(
        f"/api/v1/records/{rec}/fields",
        json={"remove_field_keys": ["Insurer"]},
        headers=owner["headers"],
    )
    assert _readable(client, friend, rec) == {}


def test_recipient_sees_only_connected_records_shared_with_them(client):
    owner, friend, cover = _setup(client)
    fam = client.get(f"/api/v1/records/{cover}", headers=owner["headers"]).json()["family_id"]

    def record(category, field, value):
        return client.post(
            "/api/v1/records",
            json={"family_id": fam, "category": category,
                  "fields": [owner["device"].encrypt_field(field, value)]},
            headers=owner["headers"],
        ).json()["id"]

    home = record("property", "Address / location", "Flat 1203, Lodha Park")
    loan = record("loans", "Lender", "HDFC")
    for target, rel in ((cover, "cover"), (loan, "mortgage")):
        r = client.post(
            f"/api/v1/records/{home}/links",
            json={"to_record": target, "relationship": rel},
            headers=owner["headers"],
        )
        assert r.status_code in (200, 201), r.text

    _share(client, owner, home, "asha.kulkarni@example.com", ["Address / location"])
    grant = _share(client, owner, cover, "asha.kulkarni@example.com", ["Insurer"]).json()

    links = client.get(f"/api/v1/records/{home}/links", headers=friend["headers"]).json()
    assert [(link["to_record"], link["relationship"]) for link in links] == [(cover, "cover")]
    assert _readable(client, friend, cover) == {"Insurer": "HDFC Ergo"}
    # The loan wasn't shared: not listed and not readable.
    assert client.get(f"/api/v1/records/{loan}", headers=friend["headers"]).status_code == 404

    # Removing access to the connected record hides it again.
    client.delete(f"/api/v1/shares/{grant['id']}", headers=owner["headers"])
    assert client.get(f"/api/v1/records/{home}/links", headers=friend["headers"]).json() == []
