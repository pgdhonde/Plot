"""ADR-005 F2: IDs made on the phone, the owner's key on records, and inbox
deliveries re-sealed on the phone."""
from __future__ import annotations

import base64
import secrets

import pytest
from sqlalchemy import select

from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import PartnerDelivery, Record, RecordField
from tests.conftest import make_user
from tests.test_activities import _seal as _seal_json
from tests.test_attachments import _attachment
from tests.test_deliveries import _deliver, _partner, _tijori_id
from tests.test_sharing_by_email import _setup, _share


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _family(client, u):
    return client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"]
    ).json()["id"]


def _new_id() -> str:
    return secrets.token_hex(16)


def test_records_take_a_phone_made_id(client):
    u = make_user(client, "ids@example.com")
    fam = _family(client, u)
    rid = _new_id()
    body = {"id": rid, "family_id": fam, "category": "insurance",
            "fields": [u["device"].encrypt_field("Insurer", "HDFC Ergo")]}
    r = client.post("/api/v1/records", json=body, headers=u["headers"])
    assert r.status_code == 201, r.text
    assert r.json()["id"] == rid

    # The same ID again is refused, and nothing is overwritten.
    again = client.post("/api/v1/records", json=body, headers=u["headers"])
    assert again.status_code == 409
    assert len(_db(client).scalars(select(Record).where(Record.id == rid)).all()) == 1

    # Not the server's ID format: refused.
    bad = client.post("/api/v1/records", json={**body, "id": "R1"}, headers=u["headers"])
    assert bad.status_code == 422

    # Older apps send none: the server makes one, as before.
    old = client.post("/api/v1/records", json={"family_id": fam, "category": "insurance"},
                      headers=u["headers"])
    assert old.status_code == 201 and len(old.json()["id"]) == 32


def test_files_and_tasks_take_a_phone_made_id(client):
    u = make_user(client, "ids2@example.com")
    fam = _family(client, u)
    rec = client.post("/api/v1/records", json={"family_id": fam, "category": "property"},
                      headers=u["headers"]).json()["id"]

    aid = _new_id()
    body = {**_attachment(u["device"], b"\xff\xd8 bill"), "id": aid}
    r = client.post(f"/api/v1/records/{rec}/attachments", json=body, headers=u["headers"])
    assert r.status_code == 201, r.text
    assert r.json()["id"] == aid
    assert client.post(f"/api/v1/records/{rec}/attachments", json=body,
                       headers=u["headers"]).status_code == 409

    tid = _new_id()
    task = {"id": tid, "kind": "Task", "content": _seal_json(u["device"], {"title": "Renew"})}
    r = client.post(f"/api/v1/records/{rec}/activities", json=task, headers=u["headers"])
    assert r.status_code == 201, r.text
    assert r.json()["id"] == tid
    assert client.post(f"/api/v1/records/{rec}/activities", json=task,
                       headers=u["headers"]).status_code == 409


def test_records_carry_the_owners_key(client):
    owner, friend, rec = _setup(client)
    owner_key = base64.b64encode(owner["device"].public).decode()
    mine = client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()
    assert mine["owner_public_key"] == owner_key

    _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"])
    seen = client.get(f"/api/v1/records/{rec}", headers=friend["headers"]).json()
    assert seen["owner_public_key"] == owner_key


def test_accepting_a_delivery_resealed_on_the_phone_copies_nothing(client):
    u = make_user(client, "buyer2@example.com")
    fam = _family(client, u)
    tid = _tijori_id(client, u)
    assert _deliver(client, _partner(client), tid).status_code == 201
    delivery = client.get("/api/v1/inbox", headers=u["headers"]).json()[0]

    # The phone opened the delivery and saved it as its own record.
    own = client.post("/api/v1/records", json={
        "id": _new_id(), "family_id": fam, "category": "legal",
        "fields": [u["device"].encrypt_field("Document name", "Sale deed - Flat 1203")],
    }, headers=u["headers"]).json()

    # Someone else's record can't be used.
    other = make_user(client, "other@example.com")
    theirs = client.post("/api/v1/records", json={
        "family_id": _family(client, other), "category": "legal"},
        headers=other["headers"]).json()
    r = client.post(f"/api/v1/inbox/{delivery['id']}/accept",
                    json={"family_id": fam, "record_id": theirs["id"]}, headers=u["headers"])
    assert r.status_code == 404

    r = client.post(f"/api/v1/inbox/{delivery['id']}/accept",
                    json={"family_id": fam, "record_id": own["id"]}, headers=u["headers"])
    assert r.status_code == 201, r.text
    assert r.json()["id"] == own["id"]

    db = _db(client)
    d = db.get(PartnerDelivery, delivery["id"])
    assert d.status == "accepted" and d.fields == [] and d.record_id == own["id"]
    # Only the phone's own field exists; the vendor's ciphertext was not copied.
    keys = [f.field_key for f in db.scalars(
        select(RecordField).where(RecordField.record_id == own["id"]))]
    assert keys == ["Document name"]
    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []
