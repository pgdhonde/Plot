"""ADR-017 slice 1: partner connections, files in deliveries, approval,
30-day expiry with a 5-day reminder."""
from __future__ import annotations

import base64
import os
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from app.api import deliveries as deliveries_api
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    ConsentLedger,
    DeliveryAttachment,
    PartnerConnection,
    PartnerDelivery,
)
from app.services import partner_inbox
from app.services.partners import create_partner
from tests.conftest import DeviceCrypto, make_user

NOTICE = {
    "notice_version": "partner-connect-1.0",
    "notice_hash": "eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead",
}


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


@pytest.fixture(autouse=True)
def _slice1_on(monkeypatch):
    # Off by default on a server (TIJORI_PARTNER_API); these tests need it on.
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "on")


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _partner(client, name="ABC & Co.", categories=("tax", "investments")):
    _, key = create_partner(_db(client), name, "ca", list(categories))
    return {"X-Tijori-Partner-Key": key}


def _family(client, u):
    r = client.post("/api/v1/families", json={"name_meta": "Kapoor"}, headers=u["headers"])
    assert r.status_code == 201
    return r.json()["id"]


def _tijori_id(client, u):
    return client.post("/api/v1/me/tijori-id", headers=u["headers"]).json()["tijori_id"]


def _connect(client, partner, tid):
    return client.post("/api/v1/partner/connections", json={"tijori_id": tid}, headers=partner)


def _decide(client, u, conn_id, action, body=None):
    return client.post(
        f"/api/v1/partners/connections/{conn_id}/{action}",
        json=body or NOTICE,
        headers=u["headers"],
    )


def _sealed(n: int) -> dict:
    return {
        "ciphertext": base64.b64encode(os.urandom(n)).decode(),
        "nonce": base64.b64encode(os.urandom(12)).decode(),
        "wrapped_dek": base64.b64encode(b"\x02" + os.urandom(92)).decode(),
    }


def _file(size=100, mime="application/pdf", fid=None):
    return {
        "id": fid or uuid.uuid4().hex,
        "kind": "document",
        "mime_type": mime,
        "size_bytes": size,
        "name": _sealed(30),
        "content": _sealed(size + 16),
    }


# ADR-021: Income tax → Income Tax Return (ITR).
_CODES = {"tax": {"category_code": "0019", "subtype_code": "0019-00001"}}


def _deliver(client, partner, tid, files=0, category="tax", idem=None, with_field=True):
    key = client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner)
    assert key.status_code == 200, key.text
    pub = base64.b64decode(key.json()["public_key"])
    fields = [DeviceCrypto().encrypt_field("Assessment year", "2025-26", pub)] if with_field else []
    return client.post(
        "/api/v1/partner/deliveries",
        json={
            "id": uuid.uuid4().hex,
            "tijori_id": tid,
            **_CODES[category],
            "title_meta": "ITR acknowledgement",
            "fields": fields,
            "files_expected": files,
        },
        headers={**partner, "Idempotency-Key": idem or uuid.uuid4().hex},
    )


# ------------------------------------------------------------------ the switch


@pytest.mark.parametrize("value", ["off", "", "yes", "true"])
def test_slice1_off_hides_connections_and_files(client, monkeypatch, value):
    monkeypatch.setattr(deliveries_api.settings, "partner_api", value)
    u = make_user(client, f"off-{value or 'empty'}@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)

    assert _connect(client, partner, tid).status_code == 404
    assert client.get("/api/v1/partners/connections", headers=u["headers"]).status_code == 404
    assert _decide(client, u, "x" * 32, "accept").status_code == 404
    assert _db(client).scalars(select(PartnerConnection)).all() == []

    r = _deliver(client, partner, tid, files=1)
    assert r.status_code == 422 and r.json()["detail"] == "files are not accepted yet"
    r = client.post(f"/api/v1/partner/deliveries/{'a' * 32}/files", json=_file(),
                    headers=partner)
    assert r.status_code == 404
    assert _db(client).scalars(select(DeliveryAttachment)).all() == []

    # Fields only (the older delivery API) still work.
    r = _deliver(client, partner, tid)
    assert r.status_code == 201, r.text
    assert r.json()["status"] == "pending"


def test_slice1_off_by_default():
    from app.core.config import Settings

    assert Settings(_env_file=None).partner_api == "off"


# ----------------------------------------------------------------- connections


def test_connect_accept_records_consent(client):
    u = make_user(client, "riya@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)

    assert _connect(client, partner, tid).json() == {"status": "pending"}
    conns = client.get("/api/v1/partners/connections", headers=u["headers"]).json()
    assert len(conns) == 1
    c = conns[0]
    assert c["partner_name"] == "ABC & Co." and c["status"] == "pending"
    assert c["categories"] == ["tax", "investments"]

    r = _decide(client, u, c["id"], "accept")
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "active"
    assert _connect(client, partner, tid).json() == {"status": "active"}

    rows = _db(client).scalars(
        select(ConsentLedger).where(ConsentLedger.purpose == "partner_connection")
    ).all()
    assert [(x.action, x.share_grant_id) for x in rows] == [("granted", c["id"])]
    assert rows[0].data_categories == ["tax", "investments"]


def test_wrong_notice_is_refused_and_nothing_changes(client):
    u = make_user(client, "notice@example.com")
    partner = _partner(client)
    _connect(client, partner, _tijori_id(client, u))
    c = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    r = _decide(client, u, c["id"], "accept",
                {"notice_version": "partner-connect-1.0", "notice_hash": "0" * 64})
    assert r.status_code == 422
    assert _db(client).get(PartnerConnection, c["id"]).status == "pending"


def test_decline_then_asking_again_too_soon(client):
    u = make_user(client, "decline@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    _connect(client, partner, tid)
    c = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    assert _decide(client, u, c["id"], "decline").json()["status"] == "declined"
    # Within 7 days the partner just learns it was declined.
    assert _connect(client, partner, tid).json() == {"status": "declined"}
    # Accepting a declined request isn't possible; only pending ones.
    assert _decide(client, u, c["id"], "accept").status_code == 409


def test_block_hides_customer_and_erases_waiting_items(client):
    u = make_user(client, "block@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    _connect(client, partner, tid)
    c = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    _decide(client, u, c["id"], "accept")
    d = _deliver(client, partner, tid, files=1).json()
    client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=_file(), headers=partner)
    assert len(client.get("/api/v1/inbox", headers=u["headers"]).json()) == 1

    assert _decide(client, u, c["id"], "block").json()["status"] == "blocked"

    # Looks exactly like an unknown Tijori ID to the partner.
    assert client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner).status_code == 404
    assert _connect(client, partner, tid).status_code == 404
    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []
    db = _db(client)
    assert db.get(PartnerDelivery, d["id"]).status == "withdrawn"
    assert db.scalars(select(DeliveryAttachment)).all() == []
    actions = [x.action for x in db.scalars(
        select(ConsentLedger).where(ConsentLedger.purpose == "partner_connection")
        .order_by(ConsentLedger.seq)).all()]
    assert actions == ["granted", "withdrawn"]


def test_disconnect_erases_waiting_items(client):
    u = make_user(client, "disc@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    _connect(client, partner, tid)
    c = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    _decide(client, u, c["id"], "accept")
    _deliver(client, partner, tid)
    assert _decide(client, u, c["id"], "disconnect").json()["status"] == "disconnected"
    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []


def test_connection_is_required_by_default():
    # ADR-022: every user has a Tijori ID, so the ID alone must never be
    # enough to send. Checks the real default, not a test override.
    from app.core.config import Settings  # noqa: PLC0415

    assert Settings.model_fields["partner_connection_required"].default is True


@pytest.mark.connection_required
def test_connection_required_switch(client):
    assert deliveries_api.settings.partner_connection_required is True
    u = make_user(client, "required@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    assert client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner).status_code == 403
    _connect(client, partner, tid)
    c = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    _decide(client, u, c["id"], "accept")
    assert _deliver(client, partner, tid).status_code == 201


def test_other_customers_cannot_decide_my_connection(client):
    u = make_user(client, "mine@example.com")
    other = make_user(client, "other@example.com")
    partner = _partner(client)
    _connect(client, partner, _tijori_id(client, u))
    c = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    assert _decide(client, other, c["id"], "accept").status_code == 404
    assert client.get("/api/v1/partners/connections", headers=other["headers"]).json() == []


# ----------------------------------------------------------------------- files


def test_delivery_with_files_hidden_until_complete(client):
    u = make_user(client, "files@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    d = _deliver(client, partner, tid, files=2).json()
    assert d["status"] == "uploading" and d["files_expected"] == 2
    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []

    first = _file()
    r = client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=first, headers=partner)
    assert r.status_code == 201 and r.json()["files_received"] == 1
    # A retry of the same file is not counted twice.
    r = client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=first, headers=partner)
    assert r.json()["files_received"] == 1
    r = client.post(f"/api/v1/partner/deliveries/{d['id']}/files",
                    json=_file(mime="image/jpeg"), headers=partner)
    assert r.json()["status"] == "pending"
    # No room for more.
    r = client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=_file(), headers=partner)
    assert r.status_code == 409

    inbox = client.get("/api/v1/inbox", headers=u["headers"]).json()
    assert len(inbox) == 1 and len(inbox[0]["files"]) == 2
    assert inbox[0]["partner_categories"] == ["tax", "investments"]
    f = inbox[0]["files"][0]
    content = client.get(
        f"/api/v1/inbox/{d['id']}/files/{f['id']}/content", headers=u["headers"]
    )
    assert content.status_code == 200 and content.json()["content"]["ciphertext"]

    other = make_user(client, "peek@example.com")
    assert client.get(
        f"/api/v1/inbox/{d['id']}/files/{f['id']}/content", headers=other["headers"]
    ).status_code == 404


def test_file_checks(client):
    u = make_user(client, "checks@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    d = _deliver(client, partner, tid, files=1).json()
    url = f"/api/v1/partner/deliveries/{d['id']}/files"
    bad_size = _file(size=100)
    bad_size["size_bytes"] = 50
    assert client.post(url, json=bad_size, headers=partner).status_code == 422
    assert client.post(url, json=_file(mime="text/html"), headers=partner).status_code == 415
    # Office and text files are for people's own uploads only (ADR-020).
    for mime in (
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "text/plain",
    ):
        assert client.post(url, json=_file(mime=mime), headers=partner).status_code == 415
    other_partner = _partner(client, name="Someone else")
    assert client.post(url, json=_file(), headers=other_partner).status_code == 404


def test_files_need_a_delivery_id_and_a_limit(client):
    u = make_user(client, "limits@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    r = client.post(
        "/api/v1/partner/deliveries",
        json={"tijori_id": tid, **_CODES["tax"], "files_expected": 1},
        headers={**partner, "Idempotency-Key": uuid.uuid4().hex},
    )
    assert r.status_code == 422
    assert _deliver(client, partner, tid, files=11).status_code == 422
    r = client.post(
        "/api/v1/partner/deliveries",
        json={"id": uuid.uuid4().hex, "tijori_id": tid, **_CODES["tax"]},
        headers={**partner, "Idempotency-Key": uuid.uuid4().hex},
    )
    assert r.status_code == 422  # nothing to deliver


# -------------------------------------------------------------------- approval


def _own_record(client, u, fam, category):
    r = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": category, "title_meta": "ITR"},
        headers=u["headers"],
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def test_approve_into_allowed_category_erases_files(client):
    u = make_user(client, "approve@example.com")
    fam = _family(client, u)
    partner = _partner(client)
    tid = _tijori_id(client, u)
    d = _deliver(client, partner, tid, files=1).json()
    client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=_file(), headers=partner)

    # Somewhere this partner may not send: refused.
    wrong = _own_record(client, u, fam, "health")
    r = client.post(f"/api/v1/inbox/{d['id']}/accept",
                    json={"family_id": fam, "record_id": wrong}, headers=u["headers"])
    assert r.status_code == 422

    # Another category the partner is allowed: fine.
    rec = _own_record(client, u, fam, "investments")
    r = client.post(f"/api/v1/inbox/{d['id']}/accept",
                    json={"family_id": fam, "record_id": rec}, headers=u["headers"])
    assert r.status_code == 201, r.text
    db = _db(client)
    assert db.get(PartnerDelivery, d["id"]).status == "accepted"
    assert db.scalars(select(DeliveryAttachment)).all() == []
    assert client.get(f"/api/v1/partner/deliveries/{d['id']}", headers=partner).json()[
        "status"] == "accepted"


def test_older_app_cannot_accept_files_without_resealing(client):
    u = make_user(client, "old@example.com")
    fam = _family(client, u)
    partner = _partner(client)
    tid = _tijori_id(client, u)
    d = _deliver(client, partner, tid, files=1).json()
    client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=_file(), headers=partner)
    r = client.post(f"/api/v1/inbox/{d['id']}/accept", json={"family_id": fam},
                    headers=u["headers"])
    assert r.status_code == 409


def test_reject_erases_files(client):
    u = make_user(client, "reject@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    d = _deliver(client, partner, tid, files=1).json()
    client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=_file(), headers=partner)
    assert client.post(f"/api/v1/inbox/{d['id']}/reject", headers=u["headers"]).status_code == 204
    assert _db(client).scalars(select(DeliveryAttachment)).all() == []


# ----------------------------------------------------------- expiry, reminders


def _age(client, delivery_id, expires_in: timedelta):
    db = _db(client)
    d = db.get(PartnerDelivery, delivery_id)
    d.expires_at = datetime.now(timezone.utc) + expires_in
    db.commit()


def test_expired_items_are_erased_and_partner_sees_it(client):
    u = make_user(client, "expire@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    d = _deliver(client, partner, tid, files=1).json()
    client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=_file(), headers=partner)
    _age(client, d["id"], timedelta(minutes=-1))

    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []
    db = _db(client)
    row = db.get(PartnerDelivery, d["id"])
    assert row.status == "expired" and row.fields == []
    assert db.scalars(select(DeliveryAttachment)).all() == []
    assert client.get(f"/api/v1/partner/deliveries/{d['id']}", headers=partner).json()[
        "status"] == "expired"


def test_daily_upkeep_expires_and_reminds_once(client, monkeypatch):
    sent = []
    monkeypatch.setattr(partner_inbox, "notify_user",
                        lambda db, user_id, kind, body=None: sent.append((user_id, kind)) or 1)
    u = make_user(client, "remind@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    soon = _deliver(client, partner, tid).json()
    later = _deliver(client, partner, tid).json()
    gone = _deliver(client, partner, tid).json()
    _age(client, soon["id"], timedelta(days=3))
    _age(client, later["id"], timedelta(days=20))
    _age(client, gone["id"], timedelta(hours=-2))

    db = _db(client)
    nothing_old = {"delivery_uploads_dropped": 0, "history_purged": 0, "support_purged": 0, "shares_expired": 0,
                   "shares_abandoned": 0, "shares_requests_expired": 0,
                   "shares_share_history_purged": 0}
    assert partner_inbox.run_upkeep(db) == {"expired": 1, "reminded": 1, **nothing_old}
    assert [k for _, k in sent] == ["delivery_expiring"]
    # Running again the same day sends nothing new.
    assert partner_inbox.run_upkeep(_db(client)) == {
        "expired": 0, "reminded": 0, **nothing_old}
    assert len(sent) == 1


def test_account_deletion_removes_connections_and_files(client):
    u = make_user(client, "bye@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    _connect(client, partner, tid)
    d = _deliver(client, partner, tid, files=1).json()
    client.post(f"/api/v1/partner/deliveries/{d['id']}/files", json=_file(), headers=partner)

    from app.services.account_deletion import delete_account  # noqa: PLC0415
    from app.models import User  # noqa: PLC0415

    db = _db(client)
    delete_account(db, db.scalars(select(User).where(User.email == "bye@example.com")).one())
    db = _db(client)
    assert db.scalars(select(PartnerConnection)).all() == []
    assert db.scalars(select(DeliveryAttachment)).all() == []
