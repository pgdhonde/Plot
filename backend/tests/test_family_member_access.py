"""Model A: being in a family gives no access to other members' records.

A member sees a record — and only the details granted — when it is shared
with them. Tasks, plans, attachments and links stay with the owner.
"""
from __future__ import annotations

import pytest

from app.core.ratelimit import limiter
from tests.conftest import make_user
from tests.test_activities import _add as add_activity
from tests.test_sharing_by_email import _share


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _family_of_two(client):
    owner = make_user(client, "owner.fam@example.com")
    member = make_user(client, "member.fam@example.com")
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=owner["headers"]
    ).json()["id"]
    r = client.post(
        f"/api/v1/families/{fam}/members",
        json={"user_email": "member.fam@example.com"},
        headers=owner["headers"],
    )
    assert r.status_code == 201, r.text
    client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": "member.fam@example.com", "name": "Asha", "relation": "family"},
        headers=owner["headers"],
    )

    def record(category, field, value, title=""):
        r = client.post(
            "/api/v1/records",
            json={"family_id": fam, "category": category, "title_meta": title,
                  "fields": [owner["device"].encrypt_field(field, value)]},
            headers=owner["headers"],
        )
        assert r.status_code == 201, r.text
        return r.json()["id"]

    home = record("property", "Address / location", "Flat 1203", title="Pune flat")
    bank = record("bank", "Bank name", "HDFC", title="HDFC savings")
    client.post(
        f"/api/v1/records/{home}/links",
        json={"to_record": bank, "relationship": "bank"},
        headers=owner["headers"],
    )
    add_activity(client, owner, home)
    return owner, member, fam, home, bank


def test_member_sees_nothing_unshared(client):
    owner, member, fam, home, bank = _family_of_two(client)
    h = member["headers"]

    assert client.get(f"/api/v1/families/{fam}/records", headers=h).json() == []
    assert client.get(f"/api/v1/families/{fam}/links", headers=h).json() == []
    assert client.get(f"/api/v1/families/{fam}/activities", headers=h).json() == []
    assert client.get(f"/api/v1/families/{fam}/flows", headers=h).json() == []
    for path in (
        f"/api/v1/records/{home}",
        f"/api/v1/records/{home}/links",
        f"/api/v1/records/{home}/link-candidates",
        f"/api/v1/records/{home}/activities",
        f"/api/v1/records/{home}/attachments",
        f"/api/v1/flows/{home}",
    ):
        assert client.get(path, headers=h).status_code == 404, path

    # Family membership doesn't let them change the owner's records either.
    assert client.patch(
        f"/api/v1/records/{home}", json={"title_meta": "x"}, headers=h
    ).status_code in (403, 404)
    assert client.post(
        f"/api/v1/records/{home}/fields",
        json={"fields": [member["device"].encrypt_field("Address / location", "x")]},
        headers=h,
    ).status_code in (403, 404)

    # The owner still sees everything.
    oh = owner["headers"]
    assert len(client.get(f"/api/v1/families/{fam}/records", headers=oh).json()) == 2
    assert len(client.get(f"/api/v1/families/{fam}/activities", headers=oh).json()) == 1


def test_shared_record_shows_in_family_space_without_linked_bank(client):
    owner, member, fam, home, bank = _family_of_two(client)
    h = member["headers"]
    assert _share(client, owner, home, "member.fam@example.com",
                  ["Address / location"]).status_code == 201

    listed = client.get(f"/api/v1/families/{fam}/records", headers=h).json()
    assert [r["id"] for r in listed] == [home]
    # The bank account linked to it wasn't shared: no link, no record.
    assert client.get(f"/api/v1/records/{home}/links", headers=h).json() == []
    assert client.get(f"/api/v1/families/{fam}/links", headers=h).json() == []
    assert client.get(f"/api/v1/records/{bank}", headers=h).status_code == 404
    # Tasks on a shared record stay the owner's.
    assert client.get(f"/api/v1/records/{home}/activities", headers=h).status_code == 404
    # Shared within their own family: shown in the family space, not again
    # under "Shared with you".
    assert client.get("/api/v1/shares", headers=h).json() == []

    # Sharing the bank too makes the connection visible.
    _share(client, owner, bank, "member.fam@example.com", ["Bank name"])
    links = client.get(f"/api/v1/records/{home}/links", headers=h).json()
    assert [link["to_record"] for link in links] == [bank]


def test_shared_with_you_names_the_source_family(client):
    owner = make_user(client, "owner.share@example.com")
    friend = make_user(client, "asha.kulkarni@example.com")
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Kulkarni"}, headers=owner["headers"]
    ).json()["id"]
    client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": "asha.kulkarni@example.com", "name": "Asha", "relation": "trusted"},
        headers=owner["headers"],
    )
    rec = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "insurance",
              "fields": [owner["device"].encrypt_field("Insurer", "HDFC Ergo")]},
        headers=owner["headers"],
    ).json()["id"]
    _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"])

    [item] = client.get("/api/v1/shares", headers=friend["headers"]).json()
    assert item["family_id"] == fam
    assert item["family_name"] == "Kulkarni"
