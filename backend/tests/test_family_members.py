"""ADR-011: people added as a Family member are members of that family.

Mahesh adds Parth as a Family member. Parth can add his own records there
(private to him until he shares them), share them with the family's members,
and see what is shared with him. Trusted contacts stay guests. Only Mahesh
manages the people list. Removing Parth deletes the records he added there.
"""
from __future__ import annotations

from app.core.ratelimit import limiter
from tests.conftest import make_user
from tests.test_sharing_by_email import _share


def _add(client, owner, fam, email, relation, name="Someone"):
    r = client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": email, "name": name, "relation": relation},
        headers=owner["headers"],
    )
    assert r.status_code == 201, r.text
    return r.json()


def _setup(client):
    limiter.reset()
    mahesh = make_user(client, "mahesh@example.com")
    parth = make_user(client, "parth@example.com")
    isha = make_user(client, "isha@example.com")
    lawyer = make_user(client, "lawyer@example.com")
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=mahesh["headers"]
    ).json()["id"]
    _add(client, mahesh, fam, "parth@example.com", "family", "Parth")
    _add(client, mahesh, fam, "isha@example.com", "family", "Isha")
    _add(client, mahesh, fam, "lawyer@example.com", "trusted", "Adv. Mehta")
    return mahesh, parth, isha, lawyer, fam


def _record(client, user, fam, title="Parth's policy"):
    return client.post(
        "/api/v1/records",
        json={
            "family_id": fam, "category": "insurance", "title_meta": title,
            "fields": [
                user["device"].encrypt_field("Insurer", "LIC"),
                user["device"].encrypt_field("Policy reference", "P-77"),
            ],
        },
        headers=user["headers"],
    )


def _family_roles(client, user):
    return {f["id"]: f["role"]
            for f in client.get("/api/v1/families", headers=user["headers"]).json()}


def test_family_member_is_a_member_and_trusted_contact_a_guest(client):
    _, parth, _, lawyer, fam = _setup(client)
    assert _family_roles(client, parth)[fam] == "member"
    assert _family_roles(client, lawyer)[fam] == "guest"


def test_member_adds_private_records_owner_cannot_see_them(client):
    mahesh, parth, _, _, fam = _setup(client)
    r = _record(client, parth, fam)
    assert r.status_code == 201, r.text
    rec = r.json()["id"]

    # Parth sees his own record in the family; Mahesh doesn't, not even its title.
    parth_sees = client.get(f"/api/v1/families/{fam}/records", headers=parth["headers"]).json()
    assert rec in [x["id"] for x in parth_sees]
    mahesh_sees = client.get(f"/api/v1/families/{fam}/records", headers=mahesh["headers"]).json()
    assert rec not in [x["id"] for x in mahesh_sees]
    assert client.get(f"/api/v1/records/{rec}", headers=mahesh["headers"]).status_code == 404


def test_trusted_contact_cannot_add_records(client):
    _, _, _, lawyer, fam = _setup(client)
    r = _record(client, lawyer, fam)
    assert r.status_code == 404  # a guest isn't a member


def test_member_shares_with_family_members_including_the_owner(client):
    mahesh, parth, isha, _, fam = _setup(client)
    rec = _record(client, parth, fam).json()["id"]

    # With the owner (not on his own people list) and another member.
    assert _share(client, parth, rec, "mahesh@example.com", ["Insurer"]).status_code == 201
    assert _share(client, parth, rec, "isha@example.com", ["Insurer"]).status_code == 201

    got = client.get(f"/api/v1/records/{rec}", headers=mahesh["headers"]).json()
    assert [f["field_key"] for f in got["fields"]] == ["Insurer"]
    assert mahesh["device"].decrypt_field(got["fields"][0]) == "LIC"
    # It appears in Mahesh's family space, not his "shared with you" inbox.
    in_family = client.get(f"/api/v1/families/{fam}/records", headers=mahesh["headers"]).json()
    assert rec in [x["id"] for x in in_family]
    assert client.get("/api/v1/shares", headers=mahesh["headers"]).json() == []


def test_member_cannot_share_with_the_owners_trusted_contacts(client):
    mahesh, parth, _, _, fam = _setup(client)
    rec = _record(client, parth, fam).json()["id"]
    r = client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": "lawyer@example.com"},
        headers=parth["headers"],
    )
    assert r.status_code == 403
    # The owner still can.
    own = _record(client, mahesh, fam, "Mahesh's").json()["id"]
    assert _share(client, mahesh, own, "lawyer@example.com", ["Insurer"]).status_code == 201


def test_member_people_list_is_the_family_only(client):
    _, parth, _, _, fam = _setup(client)
    people = client.get(f"/api/v1/families/{fam}/contacts", headers=parth["headers"]).json()
    by_email = {p["email"]: p for p in people}
    # The owner (as "member:<id>"), the other member; not the lawyer, not himself.
    assert set(by_email) == {"mahesh@example.com", "isha@example.com"}
    assert by_email["mahesh@example.com"]["id"].startswith("member:")
    assert by_email["mahesh@example.com"]["relationship"] == "Family owner"
    assert by_email["mahesh@example.com"]["status"] == "active"
    # Members can ask the owner to confirm phones together (ADR-007).
    r = client.post(
        f"/api/v1/families/{fam}/contacts/{by_email['mahesh@example.com']['id']}"
        "/confirm-request",
        headers=parth["headers"],
    )
    assert r.status_code == 204


def test_only_the_owner_manages_people(client):
    mahesh, parth, _, _, fam = _setup(client)
    r = client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": "new@example.com", "name": "New", "relation": "family"},
        headers=parth["headers"],
    )
    assert r.status_code == 403
    isha_id = next(
        p["id"]
        for p in client.get(f"/api/v1/families/{fam}/contacts",
                            headers=mahesh["headers"]).json()
        if p["email"] == "isha@example.com"
    )
    r = client.delete(f"/api/v1/families/{fam}/contacts/{isha_id}", headers=parth["headers"])
    assert r.status_code == 403


def test_removing_a_member_deletes_the_records_they_added(client):
    mahesh, parth, _, _, fam = _setup(client)
    rec = _record(client, parth, fam).json()["id"]
    assert _share(client, parth, rec, "mahesh@example.com", ["Insurer"]).status_code == 201
    own = _record(client, mahesh, fam, "Mahesh's").json()["id"]
    assert _share(client, mahesh, own, "parth@example.com", ["Insurer"]).status_code == 201

    # The owner is told how many records removing Parth deletes.
    people = client.get(f"/api/v1/families/{fam}/contacts", headers=mahesh["headers"]).json()
    p = next(x for x in people if x["email"] == "parth@example.com")
    assert p["records_added"] == 1

    r = client.delete(f"/api/v1/families/{fam}/contacts/{p['id']}", headers=mahesh["headers"])
    assert r.json() == {"removed": True, "shares_revoked": 1, "records_deleted": 1}

    # Parth's record is gone, for everyone; Mahesh's own record stays his.
    assert client.get(f"/api/v1/records/{rec}", headers=parth["headers"]).status_code == 404
    assert client.get(f"/api/v1/records/{rec}", headers=mahesh["headers"]).status_code == 404
    assert client.get(f"/api/v1/records/{own}", headers=mahesh["headers"]).status_code == 200
    # ...and the family leaves Parth's list.
    assert fam not in _family_roles(client, parth)


def test_trusted_contact_removal_deletes_nothing(client):
    mahesh, _, _, lawyer, fam = _setup(client)
    people = client.get(f"/api/v1/families/{fam}/contacts", headers=mahesh["headers"]).json()
    p = next(x for x in people if x["email"] == "lawyer@example.com")
    assert p["records_added"] == 0
    r = client.delete(f"/api/v1/families/{fam}/contacts/{p['id']}", headers=mahesh["headers"])
    assert r.json()["records_deleted"] == 0
