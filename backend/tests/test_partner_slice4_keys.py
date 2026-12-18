"""ADR-017 slice 4, step 2: staff keys fetched by Tijori from the portal."""
from __future__ import annotations

import base64
import json
import os
import socket

import pytest
from sqlalchemy import select

from app import cli
from app.api import deliveries as deliveries_api
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import Partner, PartnerStaffKey
from app.services import partner_firms
from app.services import partner_staff_keys as staff_keys
from app.services.partners import create_partner
from tests.conftest import make_user

CONNECT = {
    "notice_version": "partner-connect-1.0",
    "notice_hash": "eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead",
}
URL = "https://keys.portal.example/tijori/firms"
FIRM = "CA-00000008"


def _key() -> str:
    return base64.b64encode(os.urandom(32)).decode()


class FakePortal:
    """Stands in for the portal's key endpoint: answers by firm id."""

    def __init__(self):
        self.answers: dict[str, tuple[int, bytes]] = {}
        self.calls: list[str] = []

    def keys(self, firm_id: str, *keys: tuple[str, str], version: int = 1) -> None:
        body = {"keys": [{"key_id": k, "public_key": p, "version": version} for k, p in keys]}
        self.answers[firm_id] = (200, json.dumps(body).encode())

    def raw(self, firm_id: str, status: int, body: bytes = b"") -> None:
        self.answers[firm_id] = (status, body)

    def get(self, url: str) -> tuple[int, bytes]:
        self.calls.append(url)
        firm_id = url.rsplit("/", 2)[-2]
        status, body = self.answers.get(firm_id, (404, b""))
        if status not in (200, 404):
            raise staff_keys.KeyFetchError(f"the portal answered HTTP {status}")
        return status, body


def _public(*ips):
    def resolve(host, port):
        return [(socket.AF_INET, socket.SOCK_STREAM, 6, "", (ip, port)) for ip in ips]
    return resolve


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


@pytest.fixture(autouse=True)
def _switches(monkeypatch):
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "on")
    monkeypatch.setattr(deliveries_api.settings, "partner_firms", "on")
    monkeypatch.setattr(partner_firms, "resolve_host", _public("93.184.216.34"))


@pytest.fixture
def portal_server(monkeypatch):
    fake = FakePortal()
    monkeypatch.setattr(staff_keys, "_get", fake.get)
    return fake


@pytest.fixture
def sent(monkeypatch):
    mails: list[tuple[str, str, str]] = []
    monkeypatch.setattr(staff_keys, "send_email", lambda to, s, t: mails.append((to, s, t)))
    monkeypatch.setattr(staff_keys.settings, "partner_alert_email", "team@tijori.test")
    return mails


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _portal(client, name="FirmDesk"):
    db = _db(client)
    partner, key = create_partner(db, name, "portal", ["tax", "investments"])
    partner_firms.set_portal(db, partner, URL)
    return partner.id, key


def _h(key, firm_id=FIRM, name="Rao%20%26%20Co"):
    return {"X-Tijori-Partner-Key": key, "X-Tijori-Firm-Id": firm_id,
            "X-Tijori-Firm-Name": name, "X-Tijori-Firm-Type": "CA"}


def _firm(client, portal_id, firm_id=FIRM) -> Partner:
    return _db(client).scalars(select(Partner).where(
        Partner.parent_id == portal_id, Partner.external_id == firm_id)).one()


def _held(client, key, firm_id=FIRM):
    r = client.get("/api/v1/partner/firms/self/keys", headers=_h(key, firm_id))
    assert r.status_code == 200, r.text
    return {k["key_id"]: k for k in r.json()["keys"]}


def _changed(client, key, firm_id=FIRM):
    r = client.post("/api/v1/partner/firms/self/keys-changed", headers=_h(key, firm_id))
    assert r.status_code == 202, r.text


# ------------------------------------------------------------------ fetching


def test_keys_changed_fetches_from_the_portal(client, portal_server):
    _, key = _portal(client)
    priya, ravi = _key(), _key()
    portal_server.keys(FIRM, ("priya-1", priya), ("ravi-1", ravi))
    _changed(client, key)
    held = _held(client, key)
    assert {k: v["public_key"] for k, v in held.items()} == {"priya-1": priya, "ravi-1": ravi}
    assert portal_server.calls == [f"{URL}/{FIRM}/keys"]


def test_the_call_itself_carries_no_key(client, portal_server):
    _, key = _portal(client)
    portal_server.keys(FIRM, ("priya-1", _key()))
    # Anything sent with the call is ignored: only the fetch counts.
    r = client.post("/api/v1/partner/firms/self/keys-changed", headers=_h(key),
                    json={"keys": [{"key_id": "evil", "public_key": _key(), "version": 1}]})
    assert r.status_code == 202
    assert set(_held(client, key)) == {"priya-1"}


def test_removed_and_changed_keys(client, portal_server):
    portal_id, key = _portal(client)
    priya, ravi = _key(), _key()
    portal_server.keys(FIRM, ("priya-1", priya), ("ravi-1", ravi))
    _changed(client, key)
    new_priya = _key()
    portal_server.keys(FIRM, ("priya-1", new_priya), version=2)
    _changed(client, key)
    held = _held(client, key)
    assert set(held) == {"priya-1"}
    assert held["priya-1"]["public_key"] == new_priya
    assert held["priya-1"]["changed_at"] is not None
    rows = {r.key_id: r for r in _db(client).scalars(select(PartnerStaffKey)).all()}
    assert rows["ravi-1"].status == "removed" and rows["ravi-1"].removed_at is not None
    assert _firm(client, portal_id).id == rows["priya-1"].partner_id


@pytest.mark.parametrize("status, body, why", [
    (200, b"not json", "not JSON"),
    (200, b'{"nokeys": []}', '"keys"'),
    (200, b'{"keys": [{"key_id": "a b", "public_key": "AAAA", "version": 1}]}', "key_id"),
    (200, b'{"keys": [{"key_id": "a", "public_key": "AAAA", "version": 1}]}', "32 bytes"),
    (200, b'{"keys": [{"key_id": "a", "public_key": "%s", "version": 0}]}', "version"),
    (404, b"", "HTTP 404"),
    (500, b"", "HTTP 500"),
])
def test_a_bad_answer_changes_nothing(client, portal_server, status, body, why):
    portal_id, key = _portal(client)
    keep = _key()
    portal_server.keys(FIRM, ("priya-1", keep))
    _changed(client, key)
    portal_server.raw(FIRM, status, body.replace(b"%s", _key().encode()))
    firm = _firm(client, portal_id)
    with pytest.raises(staff_keys.KeyFetchError, match=why):
        staff_keys.refresh_firm(_db(client), firm)
    assert {k: v["public_key"] for k, v in _held(client, key).items()} == {"priya-1": keep}


def test_duplicate_keys_are_refused(client, portal_server):
    portal_id, key = _portal(client)
    same = _key()
    portal_server.keys(FIRM, ("a", same), ("b", same))
    with pytest.raises(staff_keys.KeyFetchError, match="twice"):
        staff_keys.refresh_firm(_db(client), _firm_after_first_call(client, key, portal_id))


def _firm_after_first_call(client, key, portal_id):
    client.get("/api/v1/partner/categories", headers=_h(key))
    return _firm(client, portal_id)


def test_more_than_20_keys_is_refused(client, portal_server):
    portal_id, key = _portal(client)
    portal_server.keys(FIRM, *[(f"k{i}", _key()) for i in range(21)])
    with pytest.raises(staff_keys.KeyFetchError, match="more than 20"):
        staff_keys.refresh_firm(_db(client), _firm_after_first_call(client, key, portal_id))


def test_at_most_3_new_or_changed_keys_a_day(client, portal_server):
    portal_id, key = _portal(client)
    firm = _firm_after_first_call(client, key, portal_id)
    portal_server.keys(FIRM, *[(f"k{i}", _key()) for i in range(4)])
    with pytest.raises(staff_keys.KeyFetchError, match="more than 3"):
        staff_keys.refresh_firm(_db(client), firm)
    assert _held(client, key) == {}
    portal_server.keys(FIRM, *[(f"k{i}", _key()) for i in range(3)])
    staff_keys.refresh_firm(_db(client), firm)
    assert len(_held(client, key)) == 3
    # A fourth today, even after removing one, is refused.
    portal_server.keys(FIRM, ("k0", _held(client, key)["k0"]["public_key"]), ("k9", _key()))
    with pytest.raises(staff_keys.KeyFetchError, match="more than 3"):
        staff_keys.refresh_firm(_db(client), firm)


def test_a_private_address_is_refused_at_fetch_time(client, portal_server, monkeypatch):
    portal_id, key = _portal(client)
    firm = _firm_after_first_call(client, key, portal_id)
    portal_server.keys(FIRM, ("priya-1", _key()))
    monkeypatch.setattr(partner_firms, "resolve_host", _public("10.0.0.7"))
    with pytest.raises(staff_keys.KeyFetchError, match="private or local"):
        staff_keys.refresh_firm(_db(client), firm)
    assert portal_server.calls == []


def test_redirects_are_not_followed():
    handler = staff_keys._NoRedirects()
    assert handler.redirect_request(None, None, 302, "Found", {}, "https://elsewhere") is None


def test_switched_off_firm_is_not_fetched(client, portal_server):
    portal_id, key = _portal(client)
    firm = _firm_after_first_call(client, key, portal_id)
    db = _db(client)
    partner_firms.disable_firm(db, db.get(Partner, firm.id), by="test")
    with pytest.raises(staff_keys.KeyFetchError, match="switched off"):
        staff_keys.refresh_firm(_db(client), _db(client).get(Partner, firm.id))
    r = client.post("/api/v1/partner/firms/self/keys-changed", headers=_h(key))
    assert r.status_code == 403


def test_direct_partner_has_no_firm_key_endpoints(client):
    _, key = create_partner(_db(client), "Builder", "builder", ["property"])
    h = {"X-Tijori-Partner-Key": key}
    assert client.post("/api/v1/partner/firms/self/keys-changed", headers=h).status_code == 400
    assert client.get("/api/v1/partner/firms/self/keys", headers=h).status_code == 400


# ------------------------------------------------------------------ the customer's phone


def test_customer_gets_a_connected_firms_staff_keys(client, portal_server):
    _, key = _portal(client)
    priya = _key()
    portal_server.keys(FIRM, ("priya-1", priya))
    u = make_user(client, "riya@example.com")
    tid = client.get("/api/v1/me/tijori-id", headers=u["headers"]).json()["tijori_id"]
    client.post("/api/v1/partner/connections", json={"tijori_id": tid}, headers=_h(key))
    _changed(client, key)
    conn = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    url = f"/api/v1/partners/{conn['partner_id']}/staff-keys"
    # Not before the customer accepts.
    assert client.get(url, headers=u["headers"]).status_code == 403
    client.post(f"/api/v1/partners/connections/{conn['id']}/accept", json=CONNECT,
                headers=u["headers"])
    # Only the staff the firm assigned to this customer: none yet.
    r = client.get(url, headers=u["headers"])
    assert r.status_code == 200 and r.json()["keys"] == []
    assert client.put(f"/api/v1/partner/firms/self/customers/{tid}/staff",
                      json={"key_ids": ["priya-1"]}, headers=_h(key)).status_code == 200
    r = client.get(url, headers=u["headers"])
    assert [(k["key_id"], k["public_key"]) for k in r.json()["keys"]] == [("priya-1", priya)]
    # Another customer, not connected, gets nothing.
    other = make_user(client, "other@example.com")
    assert client.get(url, headers=other["headers"]).status_code == 404


# ------------------------------------------------------------------ operator


def test_set_partner_portal_makes_a_test_call(client, portal_server):
    partner, _ = create_partner(_db(client), "FirmDesk", "portal", ["tax"])
    portal_server.raw(staff_keys.CHECK_FIRM_ID, 500)
    assert cli.main(["set-partner-portal", partner.id, "--key-url", URL]) == 1
    assert _db(client).get(Partner, partner.id).key_url == ""
    portal_server.raw(staff_keys.CHECK_FIRM_ID, 404)
    assert cli.main(["set-partner-portal", partner.id, "--key-url", URL]) == 0
    assert portal_server.calls[-1] == f"{URL}/{staff_keys.CHECK_FIRM_ID}/keys"


def test_changing_the_address_alerts_and_refetches(client, portal_server, sent):
    portal_id, key = _portal(client)
    portal_server.keys(FIRM, ("priya-1", _key()))
    _changed(client, key)
    new_url = "https://keys2.portal.example/firms"
    assert cli.main(["set-partner-portal", portal_id, "--key-url", new_url]) == 0
    assert sent and "key address changed" in sent[0][1]
    assert URL in sent[0][2] and new_url in sent[0][2]
    assert portal_server.calls[-1] == f"{new_url}/{FIRM}/keys"


def test_daily_refresh_and_digest(client, portal_server, sent):
    _, key = _portal(client)
    client.get("/api/v1/partner/categories", headers=_h(key))
    client.get("/api/v1/partner/categories", headers=_h(key, "CA-2", "Shah%20Associates"))
    portal_server.keys(FIRM, ("priya-1", _key()))
    portal_server.raw("CA-2", 500)
    assert cli.main(["partner-keys-refresh"]) == 0
    assert len(sent) == 1
    text = sent[0][2]
    assert "New firms:" in text and "Rao & Co (CA-00000008)" in text
    assert "priya-1 new" in text
    assert "failed" in text and "Shah Associates (CA-2)" in text
    # Business names and ids only: no key material.
    assert "public_key" not in text


def test_no_alert_address_no_email(client, portal_server, monkeypatch):
    calls = []
    monkeypatch.setattr(staff_keys, "send_email", lambda *a: calls.append(a))
    monkeypatch.setattr(staff_keys.settings, "partner_alert_email", "")
    _, key = _portal(client)
    client.get("/api/v1/partner/categories", headers=_h(key))
    portal_server.keys(FIRM, ("priya-1", _key()))
    assert cli.main(["partner-keys-refresh"]) == 0
    assert calls == []


# ------------------------------------------------------------------ the firm head (2026-12-18)


def _with_roles(firm_id, keys: list[tuple[str, str, str | None]]) -> bytes:
    return json.dumps({"keys": [
        {"key_id": k, "public_key": p, "version": 1, **({"role": r} if r else {})}
        for k, p, r in keys]}).encode()


def test_the_head_is_marked_and_can_move(client, portal_server):
    portal_id, key = _portal(client)
    anil, priya = _key(), _key()
    portal_server.raw(FIRM, 200, _with_roles(FIRM, [("anil-1", anil, "head"),
                                                    ("priya-1", priya, "staff")]))
    _changed(client, key)
    held = _held(client, key)
    assert held["anil-1"]["is_head"] is True and held["priya-1"]["is_head"] is False
    # Moving the mark is not a new key: no daily limit is used up.
    portal_server.raw(FIRM, 200, _with_roles(FIRM, [("anil-1", anil, None),
                                                    ("priya-1", priya, "head")]))
    changes = staff_keys.refresh_firm(_db(client), _firm(client, portal_id))
    assert changes.head == ("anil-1", "priya-1") and not changes.added and not changes.changed
    held = _held(client, key)
    assert held["anil-1"]["is_head"] is False and held["priya-1"]["is_head"] is True
    # No head at all.
    portal_server.raw(FIRM, 200, _with_roles(FIRM, [("anil-1", anil, None),
                                                    ("priya-1", priya, None)]))
    assert staff_keys.refresh_firm(_db(client), _firm(client, portal_id)).head == ("priya-1", "")
    assert not any(v["is_head"] for v in _held(client, key).values())


@pytest.mark.parametrize("roles, why", [
    (["head", "head"], "more than one key has role head"),
    (["boss", None], 'role must be "head" or "staff"'),
])
def test_bad_roles_change_nothing(client, portal_server, roles, why):
    portal_id, key = _portal(client)
    firm = _firm_after_first_call(client, key, portal_id)
    portal_server.raw(FIRM, 200, _with_roles(FIRM, [(f"k{i}", _key(), r)
                                                    for i, r in enumerate(roles)]))
    with pytest.raises(staff_keys.KeyFetchError, match=why):
        staff_keys.refresh_firm(_db(client), firm)
    assert _held(client, key) == {}


def test_a_removed_head_is_no_longer_head(client, portal_server):
    portal_id, key = _portal(client)
    anil = _key()
    portal_server.raw(FIRM, 200, _with_roles(FIRM, [("anil-1", anil, "head")]))
    _changed(client, key)
    portal_server.raw(FIRM, 200, _with_roles(FIRM, []))
    staff_keys.refresh_firm(_db(client), _firm(client, portal_id))
    row = _db(client).scalars(select(PartnerStaffKey)).one()
    assert row.status == "removed" and row.is_head is False
