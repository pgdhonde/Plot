"""ADR-003: someone on a family's people list sees that family in their list
and, inside it, only the records shared with them."""
from __future__ import annotations

from tests.conftest import make_user
from tests.test_family_workflow import _reset_limiter  # noqa: F401
from tests.test_sharing_by_email import _setup, _share


def _family_of(client, owner, rec) -> str:
    return client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()["family_id"]


def test_people_list_makes_a_guest_who_sees_only_shared_records(client):
    owner, friend, rec = _setup(client)
    fam = _family_of(client, owner, rec)
    private = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "property", "title_meta": "Not shared"},
        headers=owner["headers"],
    ).json()["id"]

    # Listed as a guest even before anything is shared.
    families = client.get("/api/v1/families", headers=friend["headers"]).json()
    assert [(f["id"], f["name_meta"], f["role"]) for f in families] == [
        (fam, "Dhonde", "guest")
    ]
    assert client.get(f"/api/v1/families/{fam}/records", headers=friend["headers"]).json() == []

    assert _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"]).status_code == 201
    got = client.get(f"/api/v1/families/{fam}/records", headers=friend["headers"]).json()
    assert [r["id"] for r in got] == [rec]
    assert private not in [r["id"] for r in got]
    assert [f["field_key"] for f in got[0]["fields"]] == ["Insurer"]

    # Nothing else of the family: its people, tasks or plans.
    for path in ("contacts", "activities", "flows", "links"):
        r = client.get(f"/api/v1/families/{fam}/{path}", headers=friend["headers"])
        assert r.status_code == 404, path
    # ...and no adding records to it.
    r = client.post("/api/v1/records", json={"family_id": fam, "category": "property"},
                    headers=friend["headers"])
    assert r.status_code == 404

    # The owner's own list is unchanged.
    mine = client.get("/api/v1/families", headers=owner["headers"]).json()
    assert [(f["id"], f["role"]) for f in mine] == [(fam, "owner")]


def test_own_families_come_first_and_members_are_not_listed_twice(client):
    owner, friend, rec = _setup(client)
    fam = _family_of(client, owner, rec)
    own = client.post("/api/v1/families", json={"name_meta": "Kulkarni"},
                      headers=friend["headers"]).json()["id"]
    families = client.get("/api/v1/families", headers=friend["headers"]).json()
    assert [(f["id"], f["role"]) for f in families] == [(own, "owner"), (fam, "guest")]

    # A real member is listed once, with their member role.
    client.post(f"/api/v1/families/{fam}/members",
                json={"user_email": "asha.kulkarni@example.com", "role": "member"},
                headers=owner["headers"])
    families = client.get("/api/v1/families", headers=friend["headers"]).json()
    assert sorted((f["id"], f["role"]) for f in families) == sorted(
        [(own, "owner"), (fam, "member")]
    )


def test_strangers_and_removed_people_see_nothing(client):
    owner, friend, rec = _setup(client)
    fam = _family_of(client, owner, rec)
    _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"])

    stranger = make_user(client, "stranger.guest@example.com")
    assert client.get("/api/v1/families", headers=stranger["headers"]).json() == []
    assert client.get(f"/api/v1/families/{fam}/records",
                      headers=stranger["headers"]).status_code == 404

    contacts = client.get(f"/api/v1/families/{fam}/contacts", headers=owner["headers"]).json()
    asha = next(c for c in contacts if c["email"] == "asha.kulkarni@example.com")
    client.delete(f"/api/v1/families/{fam}/contacts/{asha['id']}", headers=owner["headers"])
    assert client.get("/api/v1/families", headers=friend["headers"]).json() == []
    assert client.get(f"/api/v1/families/{fam}/records",
                      headers=friend["headers"]).status_code == 404
