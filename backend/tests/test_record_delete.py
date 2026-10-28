"""Deleting a record removes it and everything tied to it; only the owner may."""
from __future__ import annotations

from sqlalchemy import func, select

from app.core.db import get_db
from app.models import (
    Activity,
    ObjectCrypto,
    Record,
    RecordField,
    RecordInstruction,
    RecordLink,
    ShareGrant,
    WrappedDEK,
)
from tests.test_family_workflow import _evidence, _reset_limiter, _seal, _step  # noqa: F401
from tests.test_sharing_by_email import _setup, _share


def _count(db, model) -> int:
    return db.scalar(select(func.count()).select_from(model))


def test_owner_deletes_a_record_and_everything_tied_to_it(client):
    owner, friend, rec = _setup(client)
    assert _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"]).status_code == 201
    fam = client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()["family_id"]

    # A step with evidence, an instruction, and a link to another record.
    step, _ = _step(client, owner, rec)
    client.patch(f"/api/v1/activities/{step['id']}",
                 json={"evidence": _evidence("Policy in locker", owner)},
                 headers=owner["headers"])
    content, _ = _seal(owner["device"].public, {"instruction": "Renew every year"})
    client.put(f"/api/v1/records/{rec}/instruction", json={"content": content},
               headers=owner["headers"])
    other = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "property"},
        headers=owner["headers"],
    ).json()["id"]
    client.post(f"/api/v1/records/{other}/links",
                json={"to_record": rec, "relationship": "insurance"},
                headers=owner["headers"])

    db = next(client.app.dependency_overrides[get_db]())
    crypto_before = _count(db, ObjectCrypto)
    assert crypto_before > 0

    # Someone it was shared with can read it but not delete it.
    assert client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).status_code == 200
    r = client.delete(f"/api/v1/records/{rec}", headers=friend["headers"])
    assert r.status_code == 403

    assert client.delete(f"/api/v1/records/{rec}", headers=owner["headers"]).status_code == 204

    # Gone for both, and nothing left behind.
    assert client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).status_code == 404
    assert client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).status_code == 404
    assert client.get("/api/v1/shares", headers=friend["headers"]).json() == []
    db.expire_all()
    assert db.get(Record, rec) is None
    for model, column in (
        (RecordField, RecordField.record_id),
        (Activity, Activity.record_id),
        (RecordInstruction, RecordInstruction.record_id),
        (ShareGrant, ShareGrant.record_id),
    ):
        assert db.scalar(select(func.count()).where(column == rec)) == 0, model
    assert db.scalar(
        select(func.count()).where(
            (RecordLink.from_record == rec) | (RecordLink.to_record == rec)
        )
    ) == 0
    # The other record stays.
    assert client.get(f"/api/v1/records/{other}", headers=owner["headers"]).status_code == 200
    # Every key of the deleted record went with it (the other record has no
    # encrypted fields, so none should remain).
    assert _count(db, ObjectCrypto) == 0
    assert _count(db, WrappedDEK) == 0

    # Deleting again: not found.
    assert client.delete(f"/api/v1/records/{rec}", headers=owner["headers"]).status_code == 404


def test_outsider_cannot_tell_a_record_exists(client):
    from tests.conftest import make_user

    owner, _, rec = _setup(client)
    stranger = make_user(client, "stranger.delete@example.com")
    assert client.delete(f"/api/v1/records/{rec}", headers=stranger["headers"]).status_code == 404
    assert client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).status_code == 200
