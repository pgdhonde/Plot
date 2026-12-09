"""ADR-017 slice 2: sender and recipient on deliveries, history, the firm
directory, reporting a firm, and messages and rights requests to Tijori."""
from __future__ import annotations

import base64
import uuid
from datetime import timedelta

import pytest
from sqlalchemy import select

from app import cli
from app.api import deliveries as deliveries_api
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    ConsentLedger,
    PartnerConnection,
    PartnerDelivery,
    PartnerReport,
    RightsRequest,
    SupportMessage,
    SupportThread,
    User,
)
from app.services import partner_inbox, support
from app.services.account_deletion import delete_account
from app.services.partners import create_partner
from tests.conftest import DeviceCrypto, make_user

BLOCK_NOTICE = {
    "notice_version": "partner-connect-1.0",
    "notice_hash": "eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead",
}


@pytest.fixture(autouse=True)
def _switches_on(monkeypatch):
    limiter.reset()
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "on")
    monkeypatch.setattr(support.get_settings(), "support", "on")
    yield
    limiter.reset()


@pytest.fixture
def alerts(monkeypatch):
    """Grievance Officer emails sent, as (to, subject, text)."""
    sent = []
    monkeypatch.setattr(support.get_settings(), "grievance_email", "officer@example.com")
    monkeypatch.setattr(support, "send_email", lambda to, s, t, html=None: sent.append((to, s, t)))
    return sent


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _partner(client, name="ABC & Co."):
    p, key = create_partner(_db(client), name, "ca", ["tax", "investments"])
    return p.id, {"X-Tijori-Partner-Key": key}


def _tijori_id(client, u):
    return client.post("/api/v1/me/tijori-id", headers=u["headers"]).json()["tijori_id"]


# ADR-021: Income tax → Income Tax Return (ITR).
_TAX = {"category_code": "0019", "subtype_code": "0019-00001"}


def _deliver(client, partner, tid, **extra):
    key = client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner)
    pub = base64.b64decode(key.json()["public_key"])
    field = DeviceCrypto().encrypt_field("Assessment year", "2025-26", pub)
    return client.post(
        "/api/v1/partner/deliveries",
        json={"id": uuid.uuid4().hex, "tijori_id": tid, **_TAX,
              "title_meta": "ITR acknowledgement", "fields": [field], **extra},
        headers={**partner, "Idempotency-Key": uuid.uuid4().hex},
    )


def _person(client, partner, tid):
    key = client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner)
    pub = base64.b64decode(key.json()["public_key"])
    sealed = DeviceCrypto().encrypt_field("__for_person", "Riya Kapoor", pub)
    return {k: sealed[k] for k in ("ciphertext", "nonce", "wrapped_dek")} | {"key_version": 2}


# ------------------------------------------------------------------ switches


def test_support_off_answers_404(client, monkeypatch):
    monkeypatch.setattr(support.get_settings(), "support", "off")
    u = make_user(client, "off@example.com")
    for method, path in [("get", "/support/threads"), ("get", "/support/rights"),
                         ("post", "/support/threads"), ("post", "/support/rights")]:
        r = getattr(client, method)(f"/api/v1{path}", headers=u["headers"],
                                    **({"json": {}} if method == "post" else {}))
        assert r.status_code == 404, path


def test_partner_parts_off_answer_404(client, monkeypatch):
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "off")
    u = make_user(client, "poff@example.com")
    pid, partner = _partner(client)
    tid = _tijori_id(client, u)
    assert client.get("/api/v1/inbox/history", headers=u["headers"]).status_code == 404
    r = client.post(f"/api/v1/partners/{pid}/report", json={"reason": "spam"},
                    headers=u["headers"])
    assert r.status_code == 404
    r = _deliver(client, partner, tid, sent_by="Priya S.")
    assert r.status_code == 422


# ---------------------------------------------------- sender, recipient, history


def test_sent_by_and_for_person_reach_the_inbox_then_are_erased(client):
    u = make_user(client, "riya@example.com")
    _, partner = _partner(client)
    tid = _tijori_id(client, u)
    person = _person(client, partner, tid)
    r = _deliver(client, partner, tid, sent_by="Priya S., Tax team", for_person=person)
    assert r.status_code == 201, r.text

    item = client.get("/api/v1/inbox", headers=u["headers"]).json()[0]
    assert item["sent_by"] == "Priya S., Tax team"
    assert item["for_person"]["ciphertext"] == person["ciphertext"]
    assert u["device"].decrypt_field(item["for_person"]) == "Riya Kapoor"

    assert client.post(f"/api/v1/inbox/{item['id']}/reject",
                       headers=u["headers"]).status_code == 204
    d = _db(client).get(PartnerDelivery, item["id"])
    assert d.for_person is None and d.fields == []
    assert d.sent_by == "Priya S., Tax team"  # kept for the history


def test_for_person_rules(client):
    u = make_user(client, "rules@example.com")
    _, partner = _partner(client)
    tid = _tijori_id(client, u)
    person = _person(client, partner, tid)
    # Must be envelope v2.
    r = _deliver(client, partner, tid, for_person=person | {"key_version": 1})
    assert r.status_code == 422
    # Must be base64.
    r = _deliver(client, partner, tid, for_person=person | {"ciphertext": "not base64!"})
    assert r.status_code == 422
    # Needs the delivery id it is bound to (a v1 field alone wouldn't).
    v1 = DeviceCrypto().encrypt_field("Assessment year", "2025-26")
    r = client.post(
        "/api/v1/partner/deliveries",
        json={"tijori_id": tid, **_TAX, "fields": [v1], "for_person": person},
        headers={**partner, "Idempotency-Key": uuid.uuid4().hex},
    )
    assert r.status_code == 422


def test_history_shows_decided_items_only_and_only_mine(client):
    u = make_user(client, "hist@example.com")
    other = make_user(client, "other@example.com")
    _, partner = _partner(client)
    tid = _tijori_id(client, u)
    first = _deliver(client, partner, tid, sent_by="Priya").json()["id"]
    _deliver(client, partner, tid)  # still waiting: not history
    _deliver(client, partner, _tijori_id(client, other))
    client.post(f"/api/v1/inbox/{first}/reject", headers=u["headers"])

    rows = client.get("/api/v1/inbox/history", headers=u["headers"]).json()
    assert [(r["id"], r["status"], r["sent_by"]) for r in rows] == [(first, "rejected", "Priya")]
    assert rows[0]["partner_name"] == "ABC & Co."
    assert client.get("/api/v1/inbox/history", headers=other["headers"]).json() == []


def test_history_is_kept_for_12_months(client):
    u = make_user(client, "old@example.com")
    _, partner = _partner(client)
    tid = _tijori_id(client, u)
    did = _deliver(client, partner, tid).json()["id"]
    client.post(f"/api/v1/inbox/{did}/reject", headers=u["headers"])
    db = _db(client)
    later = partner_inbox.now() + timedelta(days=366)
    assert partner_inbox.purge_history(db, at=later - timedelta(days=2)) == 0
    assert partner_inbox.purge_history(db, at=later) == 1
    assert db.get(PartnerDelivery, did) is None


# ----------------------------------------------------------- firm directory


def test_directory_details_show_on_connections(client):
    u = make_user(client, "dir@example.com")
    pid, partner = _partner(client)
    tid = _tijori_id(client, u)
    client.post("/api/v1/partner/connections", json={"tijori_id": tid}, headers=partner)
    assert cli.main(["update-partner", pid, "--phone", "+91 22 1234 5678",
                     "--grievance", "grievance@abc.example"]) == 0
    conn = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    assert conn["contacts"] == {"phone": "+91 22 1234 5678",
                                "grievance_contact": "grievance@abc.example"}
    # "" clears a value.
    cli.main(["update-partner", pid, "--phone", ""])
    conn = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    assert conn["contacts"] == {"grievance_contact": "grievance@abc.example"}


# ------------------------------------------------------------- report a firm


def test_report_only_a_firm_i_dealt_with(client, alerts):
    u = make_user(client, "rep@example.com")
    pid, _ = _partner(client)
    r = client.post(f"/api/v1/partners/{pid}/report", json={"reason": "spam"},
                    headers=u["headers"])
    assert r.status_code == 404
    r = client.post("/api/v1/partners/nope/report", json={"reason": "spam"},
                    headers=u["headers"])
    assert r.status_code == 404
    assert alerts == []


def test_report_and_block_a_firm_that_only_sent_documents(client, alerts):
    u = make_user(client, "block@example.com")
    pid, partner = _partner(client)
    tid = _tijori_id(client, u)
    _deliver(client, partner, tid)

    r = client.post(
        f"/api/v1/partners/{pid}/report",
        json={"reason": "impersonation", "note": "Not my CA", "block": True, **BLOCK_NOTICE},
        headers=u["headers"],
    )
    assert r.status_code == 201, r.text
    assert r.json()["blocked"] is True
    db = _db(client)
    assert db.scalars(select(PartnerReport)).one().note == "Not my CA"
    conn = db.scalars(select(PartnerConnection)).one()
    assert conn.status == "blocked"
    consent = db.scalars(
        select(ConsentLedger).where(ConsentLedger.purpose == "partner_connection")
    ).one()
    assert consent.action == "refused"
    # Its waiting delivery is gone and it can't send again.
    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []
    key = client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner)
    assert key.status_code == 404
    # The alert names the report, not the note.
    assert len(alerts) == 1 and "Not my CA" not in alerts[0][2]


def test_block_needs_the_notice(client):
    u = make_user(client, "notice2@example.com")
    pid, partner = _partner(client)
    _deliver(client, partner, _tijori_id(client, u))
    r = client.post(f"/api/v1/partners/{pid}/report",
                    json={"reason": "spam", "block": True}, headers=u["headers"])
    assert r.status_code == 422
    assert _db(client).scalars(select(PartnerReport)).all() == []


# ------------------------------------------------------- messages to Tijori


def _new_thread(client, u, **extra):
    body = {"kind": "grievance", "subject": "Wrong charge", "body": "I was charged twice."}
    return client.post("/api/v1/support/threads", json=body | extra, headers=u["headers"])


def test_message_round_trip(client, alerts):
    u = make_user(client, "msg@example.com")
    r = _new_thread(client, u)
    assert r.status_code == 201, r.text
    t = r.json()
    assert t["reference"].startswith("MSG-") and len(t["reference"]) == 10
    assert t["status"] == "sent"
    assert [m["body"] for m in t["messages"]] == ["I was charged twice."]
    # The alert has the reference and type, never the text.
    assert len(alerts) == 1
    to, subject, text = alerts[0]
    assert to == "officer@example.com" and t["reference"] in subject
    assert "charged twice" not in text and "Wrong charge" not in text

    # The team reads, answers and closes it.
    assert cli.main(["support-show", t["reference"]]) == 0
    assert client.get(f"/api/v1/support/threads/{t['id']}",
                      headers=u["headers"]).json()["status"] == "received"
    assert cli.main(["support-reply", t["reference"], "We have refunded it."]) == 0
    got = client.get(f"/api/v1/support/threads/{t['id']}", headers=u["headers"]).json()
    assert got["status"] == "responded"
    assert [(m["sender"], m["body"]) for m in got["messages"]][-1] == (
        "tijori", "We have refunded it.")

    # The customer answers back; then it is closed and can't be added to.
    r = client.post(f"/api/v1/support/threads/{t['id']}/messages",
                    json={"body": "Thanks"}, headers=u["headers"])
    assert r.status_code == 201 and r.json()["status"] == "sent"
    assert cli.main(["support-close", t["reference"]]) == 0
    r = client.post(f"/api/v1/support/threads/{t['id']}/messages",
                    json={"body": "One more"}, headers=u["headers"])
    assert r.status_code == 409


def test_others_cannot_see_my_messages(client):
    u = make_user(client, "mine@example.com")
    other = make_user(client, "nosy@example.com")
    t = _new_thread(client, u).json()
    assert client.get(f"/api/v1/support/threads/{t['id']}",
                      headers=other["headers"]).status_code == 404
    r = client.post(f"/api/v1/support/threads/{t['id']}/messages",
                    json={"body": "hi"}, headers=other["headers"])
    assert r.status_code == 404
    assert client.get("/api/v1/support/threads", headers=other["headers"]).json() == []


def test_ten_new_messages_a_day(client):
    u = make_user(client, "limit@example.com")
    for _ in range(10):
        assert _new_thread(client, u).status_code == 201
    assert _new_thread(client, u).status_code == 429


def test_a_message_about_a_firm_names_only_my_firms(client):
    u = make_user(client, "firm@example.com")
    pid, partner = _partner(client)
    other_pid, _ = _partner(client, "Other & Co.")
    _deliver(client, partner, _tijori_id(client, u))
    r = _new_thread(client, u, kind="partner", partner_id=other_pid)
    assert r.status_code == 404
    r = _new_thread(client, u, kind="partner", partner_id=pid)
    assert r.status_code == 201 and r.json()["partner_name"] == "ABC & Co."


# --------------------------------------------------------- rights requests


def test_rights_request_round_trip(client, alerts):
    u = make_user(client, "rights@example.com")
    r = client.post("/api/v1/support/rights",
                    json={"right": "nomination", "details": "My nominee is my sister."},
                    headers=u["headers"])
    assert r.status_code == 201, r.text
    req = r.json()
    assert req["reference"].startswith("DP-") and req["status"] == "sent"
    assert "sister" not in alerts[0][2]
    cli.main(["support-reply", req["reference"], "Recorded."])
    rows = client.get("/api/v1/support/rights", headers=u["headers"]).json()
    assert rows[0]["status"] == "responded" and rows[0]["response"] == "Recorded."
    r = client.post("/api/v1/support/rights", json={"right": "wishes", "details": "x"},
                    headers=u["headers"])
    assert r.status_code == 422


# ------------------------------------------------- deletion and retention


def test_account_deletion_keeps_grievances_and_rights_for_three_years(client):
    u = make_user(client, "gone@example.com")
    pid, partner = _partner(client)
    _deliver(client, partner, _tijori_id(client, u))
    grievance = _new_thread(client, u).json()
    general = _new_thread(client, u, kind="general", subject="Hi").json()
    client.post("/api/v1/support/rights", json={"right": "erasure", "details": "Delete"},
                headers=u["headers"])
    client.post(f"/api/v1/partners/{pid}/report", json={"reason": "spam"},
                headers=u["headers"])

    db = _db(client)
    delete_account(db, db.get(User, u["id"]))
    db.expire_all()

    kept = db.get(SupportThread, grievance["id"])
    assert kept is not None and kept.user_id is None and kept.email == "gone@example.com"
    assert kept.retain_until is not None
    assert db.get(SupportThread, general["id"]) is None
    assert db.scalars(
        select(SupportMessage).where(SupportMessage.thread_id == general["id"])
    ).all() == []
    rights = db.scalars(select(RightsRequest)).one()
    assert rights.user_id is None and rights.retain_until is not None
    assert db.scalars(select(PartnerReport)).all() == []

    # Gone once the three years are over.
    later = kept.retain_until + timedelta(seconds=1)
    assert support.purge_retained(db, at=later) == 2
    assert db.scalars(select(SupportThread)).all() == []
    assert db.scalars(select(RightsRequest)).all() == []


# ------------------------------------------------------- privacy & consent


def test_consent_history_names_the_connection(client):
    u = make_user(client, "consent@example.com")
    _, partner = _partner(client)
    tid = _tijori_id(client, u)
    client.post("/api/v1/partner/connections", json={"tijori_id": tid}, headers=partner)
    conn = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    client.post(f"/api/v1/partners/connections/{conn['id']}/accept",
                json=BLOCK_NOTICE, headers=u["headers"])
    rows = [r for r in client.get("/api/v1/consent", headers=u["headers"]).json()
            if r["purpose_id"] == "partner_connection"]
    assert [(r["action"], r["relationship_id"]) for r in rows] == [("granted", conn["id"])]
