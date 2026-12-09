"""Vendor deliveries: partner auth, scoping, idempotency, zero-knowledge inbox, audit."""
from __future__ import annotations

import base64

import pytest
from sqlalchemy import select

from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import AuditEvent, PartnerDelivery, RecordField
from app.services.partners import create_partner
from tests.conftest import DeviceCrypto, make_user


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _partner(client, categories=("property", "legal")):
    _, key = create_partner(_db(client), "Lodha Group", "builder", list(categories))
    return {"X-Tijori-Partner-Key": key}


def _family(client, u):
    r = client.post("/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"])
    assert r.status_code == 201
    return r.json()["id"]


def _tijori_id(client, u):
    r = client.post("/api/v1/me/tijori-id", headers=u["headers"])
    assert r.status_code == 200, r.text
    return r.json()["tijori_id"]


def _deliver(client, partner_hdr, tijori_id, idem="idem-0001", category="legal", value=None):
    key = client.get(f"/api/v1/partner/recipients/{tijori_id}/key", headers=partner_hdr)
    assert key.status_code == 200, key.text
    recipient_public = base64.b64decode(key.json()["public_key"])
    vendor = DeviceCrypto()  # the vendor's own sealing side
    fields = [
        vendor.encrypt_field("Document name", value or "Sale deed - Flat 1203", recipient_public),
        vendor.encrypt_field("Registry reference", "MUM/2026/88231", recipient_public),
    ]
    return client.post(
        "/api/v1/partner/deliveries",
        json={
            "tijori_id": tijori_id,
            # ADR-021 codes: Legal documents → Agreement / Contract.
            "category_code": {"legal": "0016", "bank": "0001"}[category],
            "subtype_code": {"legal": "0016-00001", "bank": "0001-00001"}[category],
            "title_meta": "Sale deed",
            "fields": fields,
        },
        headers={**partner_hdr, "Idempotency-Key": idem},
    )


def test_end_to_end_delivery_accept_and_decrypt(client):
    u = make_user(client, "buyer@example.com")
    fam = _family(client, u)
    partner = _partner(client)
    tid = _tijori_id(client, u)

    r = _deliver(client, partner, tid)
    assert r.status_code == 201, r.text

    inbox = client.get("/api/v1/inbox", headers=u["headers"]).json()
    assert len(inbox) == 1 and inbox[0]["partner_name"] == "Lodha Group"

    rec = client.post(
        f"/api/v1/inbox/{inbox[0]['id']}/accept", json={"family_id": fam}, headers=u["headers"]
    )
    assert rec.status_code == 201, rec.text
    fields = {f["field_key"]: f for f in rec.json()["fields"]}
    # Only the recipient's device can open what the vendor sealed.
    assert u["device"].decrypt_field(fields["Document name"]) == "Sale deed - Flat 1203"

    db = _db(client)
    stored = db.scalars(select(RecordField)).all()
    assert all(b"Sale deed" not in f.ciphertext for f in stored)
    delivery = db.get(PartnerDelivery, inbox[0]["id"])
    assert delivery.status == "accepted" and delivery.fields == []

    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []


def test_idempotent_retry_does_not_duplicate(client):
    u = make_user(client, "retry@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    first = _deliver(client, partner, tid, idem="same-key-1")
    second = _deliver(client, partner, tid, idem="same-key-1")
    assert first.json()["id"] == second.json()["id"]
    assert len(client.get("/api/v1/inbox", headers=u["headers"]).json()) == 1


def test_bad_key_and_wrong_category_are_rejected_and_audited(client):
    u = make_user(client, "scope@example.com")
    tid = _tijori_id(client, u)
    bad = client.get(
        f"/api/v1/partner/recipients/{tid}/key",
        headers={"X-Tijori-Partner-Key": "tpk_000000000000_nope"},
    )
    assert bad.status_code == 401

    partner = _partner(client, categories=("legal",))
    r = _deliver(client, partner, tid, category="bank")
    assert r.status_code == 403

    types = {e.type for e in _db(client).scalars(select(AuditEvent)).all()}
    assert {"partner.auth_failed", "partner.category_denied"} <= types
    assert client.get("/api/v1/audit/verify", headers=u["headers"]).json()["intact"] is True


def test_rotated_tijori_id_stops_working(client):
    u = make_user(client, "rotate@example.com")
    partner = _partner(client)
    old = _tijori_id(client, u)
    new = _tijori_id(client, u)
    assert old != new
    r = client.get(f"/api/v1/partner/recipients/{old}/key", headers=partner)
    assert r.status_code == 404
    client.delete("/api/v1/me/tijori-id", headers=u["headers"])
    r = client.get(f"/api/v1/partner/recipients/{new}/key", headers=partner)
    assert r.status_code == 404


def test_other_users_cannot_touch_my_inbox(client):
    owner = make_user(client, "owner@example.com")
    intruder = make_user(client, "intruder@example.com")
    intruder_fam = _family(client, intruder)
    partner = _partner(client)
    _deliver(client, partner, _tijori_id(client, owner))
    item = client.get("/api/v1/inbox", headers=owner["headers"]).json()[0]

    r = client.post(
        f"/api/v1/inbox/{item['id']}/accept",
        json={"family_id": intruder_fam},
        headers=intruder["headers"],
    )
    assert r.status_code == 404
    r = client.post(f"/api/v1/inbox/{item['id']}/reject", headers=intruder["headers"])
    assert r.status_code == 404


def test_partner_rate_limit(client):
    u = make_user(client, "rate@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    codes = [
        client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner).status_code
        for _ in range(70)
    ]
    assert 429 in codes


def test_family_links_endpoint(client):
    u = make_user(client, "links@example.com")
    fam = _family(client, u)
    a = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "property"}, headers=u["headers"]
    ).json()["id"]
    b = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "legal"}, headers=u["headers"]
    ).json()["id"]
    client.post(
        f"/api/v1/records/{a}/links",
        json={"to_record": b, "relationship": "papers"},
        headers=u["headers"],
    )
    links = client.get(f"/api/v1/families/{fam}/links", headers=u["headers"]).json()
    assert links == [
        {"id": links[0]["id"], "from_record": a, "to_record": b, "relationship": "papers"}
    ]
    outsider = make_user(client, "outsider@example.com")
    assert client.get(f"/api/v1/families/{fam}/links", headers=outsider["headers"]).status_code == 404
