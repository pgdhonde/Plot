"""Vendor deliveries: partner auth, scoping, idempotency, zero-knowledge inbox, audit."""
from __future__ import annotations

import base64

import pytest
from sqlalchemy import select

from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import AuditEvent, PartnerDelivery, RecordField, TijoriHandle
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


def test_tijori_id_is_created_at_signup_and_never_replaced(client):
    # ADR-022: created with the encryption keys; the user can't replace it.
    u = make_user(client, "permanent@example.com")
    first = client.get("/api/v1/me/tijori-id", headers=u["headers"]).json()
    assert first["tijori_id"] and first["paused"] is False
    # Older builds' "replace" gets the same ID back.
    again = client.post("/api/v1/me/tijori-id", headers=u["headers"]).json()
    assert again["tijori_id"] == first["tijori_id"]
    handles = _db(client).scalars(
        select(TijoriHandle).where(TijoriHandle.user_id == u["id"])
    ).all()
    assert len(handles) == 1
    types = [e.type for e in _db(client).scalars(select(AuditEvent)).all()]
    assert "tijori_id.rotated" not in types


def test_paused_tijori_id_looks_unknown_and_resumes_unchanged(client):
    u = make_user(client, "pause@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    key_url = f"/api/v1/partner/recipients/{tid}/key"
    assert client.get(key_url, headers=partner).status_code == 200

    r = client.put("/api/v1/me/tijori-id/pause", json={"paused": True}, headers=u["headers"])
    assert r.json() == {"tijori_id": tid, "paused": True}
    assert client.get(key_url, headers=partner).status_code == 404
    # Delivering needs the key first, so try a delivery sealed earlier.
    r = client.post("/api/v1/partner/deliveries",
                    json={"tijori_id": tid, "category_code": "0016",
                          "subtype_code": "0016-00001", "title_meta": "Sale deed",
                          "fields": [DeviceCrypto().encrypt_field("Document name", "x")]},
                    headers={**partner, "Idempotency-Key": "paused-02"})
    assert r.status_code == 404

    r = client.put("/api/v1/me/tijori-id/pause", json={"paused": False}, headers=u["headers"])
    assert r.json() == {"tijori_id": tid, "paused": False}
    assert client.get(key_url, headers=partner).status_code == 200


def test_old_turn_off_pauses_instead(client):
    u = make_user(client, "turnoff@example.com")
    tid = _tijori_id(client, u)
    r = client.delete("/api/v1/me/tijori-id", headers=u["headers"])
    assert r.json() == {"tijori_id": tid, "paused": True}
    assert client.get("/api/v1/me/tijori-id", headers=u["headers"]).json()["tijori_id"] == tid


def test_backfill_keeps_ids_and_respects_switched_off(client):
    from app.services.partners import backfill_tijori_ids

    keep = make_user(client, "keep@example.com")
    off = make_user(client, "off@example.com")
    missing = make_user(client, "missing@example.com")
    db = _db(client)
    kept = _tijori_id(client, keep)
    # Before ADR-022: one user switched theirs off, one never made one.
    for h in db.scalars(select(TijoriHandle).where(TijoriHandle.user_id == off["id"])).all():
        h.active = False
    for h in db.scalars(
        select(TijoriHandle).where(TijoriHandle.user_id == missing["id"])
    ).all():
        db.delete(h)
    db.commit()

    assert backfill_tijori_ids(db) == (2, 1)
    assert backfill_tijori_ids(db) == (0, 0)  # safe to re-run
    assert _tijori_id(client, keep) == kept
    off_now = client.get("/api/v1/me/tijori-id", headers=off["headers"]).json()
    assert off_now["paused"] is True
    missing_now = client.get("/api/v1/me/tijori-id", headers=missing["headers"]).json()
    assert missing_now["tijori_id"] and missing_now["paused"] is False


def test_support_can_replace_an_id(client):
    from app.services.partners import replace_tijori_id

    u = make_user(client, "abuse@example.com")
    partner = _partner(client)
    old = _tijori_id(client, u)
    client.put("/api/v1/me/tijori-id/pause", json={"paused": True}, headers=u["headers"])
    db = _db(client)
    replace_tijori_id(db, u["id"])
    db.commit()
    now = client.get("/api/v1/me/tijori-id", headers=u["headers"]).json()
    assert now["tijori_id"] != old and now["paused"] is True  # pause carries over
    client.put("/api/v1/me/tijori-id/pause", json={"paused": False}, headers=u["headers"])
    assert client.get(f"/api/v1/partner/recipients/{old}/key", headers=partner).status_code == 404
    assert client.get(f"/api/v1/partner/recipients/{now['tijori_id']}/key",
                      headers=partner).status_code == 200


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
