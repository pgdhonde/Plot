"""ADR-017 slice 4, step 1: firms behind a partner portal."""
from __future__ import annotations

import socket

import pytest
from sqlalchemy import select

from app import cli
from app.api import deliveries as deliveries_api
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import Partner, PartnerConnection
from app.services import partner_firms
from app.services.partners import create_partner
from tests.conftest import make_user

CONNECT = {
    "notice_version": "partner-connect-1.0",
    "notice_hash": "eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead",
}
URL = "https://keys.portal.example/tijori/firms"


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


@pytest.fixture(autouse=True)
def _switches(monkeypatch):
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "on")
    monkeypatch.setattr(deliveries_api.settings, "partner_firms", "on")


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _portal(client, name="FirmDesk", categories=("tax", "investments", "legal", "wills")):
    db = _db(client)
    partner, key = create_partner(db, name, "portal", list(categories))
    partner_firms.set_portal(db, partner, URL)
    return partner.id, key


def _h(key, firm_id="CA-00000008", name="Rao%20%26%20Co", kind="CA"):
    h = {"X-Tijori-Partner-Key": key}
    if firm_id is not None:
        h["X-Tijori-Firm-Id"] = firm_id
    if name is not None:
        h["X-Tijori-Firm-Name"] = name
    if kind is not None:
        h["X-Tijori-Firm-Type"] = kind
    return h


def _tid(client, u):
    return client.get("/api/v1/me/tijori-id", headers=u["headers"]).json()["tijori_id"]


def _connect(client, headers, tid):
    return client.post("/api/v1/partner/connections", json={"tijori_id": tid}, headers=headers)


def _firm_rows(client, portal_id):
    return _db(client).scalars(select(Partner).where(Partner.parent_id == portal_id)).all()


# ------------------------------------------------------------------ headers


def test_portal_needs_the_switch(client, monkeypatch):
    _, key = _portal(client)
    monkeypatch.setattr(deliveries_api.settings, "partner_firms", "off")
    r = client.get("/api/v1/partner/categories", headers=_h(key))
    assert r.status_code == 400
    assert "not switched on" in r.json()["detail"]


def test_portal_call_without_a_firm_is_refused(client):
    _, key = _portal(client)
    r = client.get("/api/v1/partner/categories", headers={"X-Tijori-Partner-Key": key})
    assert r.status_code == 400


def test_direct_partner_may_not_send_firm_headers(client):
    _, key = create_partner(_db(client), "Builder", "builder", ["property"])
    assert client.get("/api/v1/partner/categories",
                      headers={"X-Tijori-Partner-Key": key}).status_code == 200
    r = client.get("/api/v1/partner/categories", headers=_h(key))
    assert r.status_code == 400


@pytest.mark.parametrize("over", [
    {"firm_id": "CA 0008"},                     # space
    {"firm_id": "x" * 41},                      # too long
    {"name": "R"},                              # too short
    {"name": "Rao%0ACo"},                       # control character
    {"name": "Rao%E2%80%AECo"},                 # right-to-left override
    {"name": "%FF%FE"},                         # not UTF-8
    {"name": "Tijori%20Advisors"},              # contains Tijori
    {"kind": "utility"},                        # not a firm kind
    {"kind": None},                             # missing
])
def test_bad_firm_headers(client, over):
    portal_id, key = _portal(client)
    r = client.get("/api/v1/partner/categories", headers=_h(key, **over))
    assert r.status_code == 400, r.text
    assert _firm_rows(client, portal_id) == []


# ------------------------------------------------------------------ firms


def test_firm_created_once_with_its_categories(client):
    portal_id, key = _portal(client)
    for _ in range(2):
        r = client.get("/api/v1/partner/categories", headers=_h(key))
        assert r.status_code == 200
    rows = _firm_rows(client, portal_id)
    assert len(rows) == 1
    firm = rows[0]
    assert (firm.name, firm.kind, firm.external_id) == ("Rao & Co", "ca", "CA-00000008")
    # The CA list, narrowed to the portal's own categories.
    assert firm.allowed_categories == ["tax", "investments"]
    assert len(r.json()) == 2


def test_firm_row_has_no_key_of_its_own(client):
    portal_id, key = _portal(client)
    client.get("/api/v1/partner/categories", headers=_h(key))
    firm = _firm_rows(client, portal_id)[0]
    forged = f"tpk_{firm.key_prefix}_anything"
    r = client.get("/api/v1/partner/categories", headers={"X-Tijori-Partner-Key": forged})
    assert r.status_code == 401


def test_same_firm_id_on_two_portals_is_two_firms(client):
    a_id, a_key = _portal(client, "PortalA")
    b_id, b_key = _portal(client, "PortalB")
    client.get("/api/v1/partner/categories", headers=_h(a_key))
    client.get("/api/v1/partner/categories", headers=_h(b_key))
    a, b = _firm_rows(client, a_id), _firm_rows(client, b_id)
    assert len(a) == len(b) == 1 and a[0].id != b[0].id


def test_rename_is_recorded_and_type_cannot_change(client):
    portal_id, key = _portal(client)
    client.get("/api/v1/partner/categories", headers=_h(key))
    client.get("/api/v1/partner/categories", headers=_h(key, name="Rao%20and%20Co"))
    firm = _firm_rows(client, portal_id)[0]
    assert (firm.name, firm.previous_name) == ("Rao and Co", "Rao & Co")
    assert firm.renamed_at is not None
    r = client.get("/api/v1/partner/categories",
                   headers=_h(key, name="Rao%20and%20Co", kind="lawyer"))
    assert r.status_code == 409


def test_new_firms_per_day_limit(client, monkeypatch):
    monkeypatch.setattr(partner_firms.settings, "partner_portal_new_firms_per_day", 2)
    _, key = _portal(client)
    codes = [client.get("/api/v1/partner/categories",
                        headers=_h(key, firm_id=f"CA-{i}")).status_code for i in range(3)]
    assert codes == [200, 200, 429]
    # Known firms still work.
    assert client.get("/api/v1/partner/categories",
                      headers=_h(key, firm_id="CA-0")).status_code == 200


# ------------------------------------------------------------------ consent per firm


@pytest.mark.connection_required
def test_accepting_one_firm_does_not_accept_another(client):
    _, key = _portal(client)
    rao = _h(key)
    shah = _h(key, firm_id="CA-00000009", name="Shah%20Associates")
    u = make_user(client, "riya@example.com")
    tid = _tid(client, u)
    assert _connect(client, rao, tid).json()["status"] == "pending"
    assert _connect(client, shah, tid).json()["status"] == "pending"

    conns = client.get("/api/v1/partners/connections", headers=u["headers"]).json()
    assert sorted(c["partner_name"] for c in conns) == ["Rao & Co", "Shah Associates"]
    assert {c["via"] for c in conns} == {"FirmDesk"}
    rao_conn = next(c for c in conns if c["partner_name"] == "Rao & Co")
    r = client.post(f"/api/v1/partners/connections/{rao_conn['id']}/accept", json=CONNECT,
                    headers=u["headers"])
    assert r.status_code == 200, r.text

    assert client.get(f"/api/v1/partner/recipients/{tid}/key", headers=rao).status_code == 200
    assert client.get(f"/api/v1/partner/recipients/{tid}/key", headers=shah).status_code == 403


@pytest.mark.connection_required
def test_blocking_one_firm_leaves_the_other(client):
    _, key = _portal(client)
    rao, shah = _h(key), _h(key, firm_id="CA-9", name="Shah%20Associates")
    u = make_user(client, "block@example.com")
    tid = _tid(client, u)
    _connect(client, rao, tid)
    _connect(client, shah, tid)
    conns = client.get("/api/v1/partners/connections", headers=u["headers"]).json()
    by_name = {c["partner_name"]: c for c in conns}
    assert client.post(f"/api/v1/partners/connections/{by_name['Shah Associates']['id']}/block",
                       json=CONNECT, headers=u["headers"]).status_code == 200
    assert client.post(f"/api/v1/partners/connections/{by_name['Rao & Co']['id']}/accept",
                       json=CONNECT, headers=u["headers"]).status_code == 200
    assert client.get(f"/api/v1/partner/recipients/{tid}/key", headers=shah).status_code == 404
    assert client.get(f"/api/v1/partner/recipients/{tid}/key", headers=rao).status_code == 200


# ------------------------------------------------------------------ keys and switching off


def test_firm_key_upload_is_refused(client):
    _, key = _portal(client)
    r = client.put("/api/v1/partner/key", json={"public_key": "A" * 43 + "="},
                   headers=_h(key))
    assert r.status_code == 409


def test_portal_switches_a_firm_off_for_good(client):
    portal_id, key = _portal(client)
    assert client.post("/api/v1/partner/firms/self/disable",
                       headers=_h(key)).json()["status"] == "disabled"
    assert client.get("/api/v1/partner/categories", headers=_h(key)).status_code == 403
    assert _firm_rows(client, portal_id)[0].status == "revoked"
    # Other firms are unaffected.
    assert client.get("/api/v1/partner/categories",
                      headers=_h(key, firm_id="CA-2")).status_code == 200


def test_direct_partner_cannot_use_disable(client):
    _, key = create_partner(_db(client), "Builder", "builder", ["property"])
    r = client.post("/api/v1/partner/firms/self/disable", headers={"X-Tijori-Partner-Key": key})
    assert r.status_code == 400


def test_tijori_team_switches_a_firm_off(client):
    portal_id, key = _portal(client)
    client.get("/api/v1/partner/categories", headers=_h(key))
    assert cli.main(["revoke-partner", portal_id, "--firm", "CA-00000008"]) == 0
    assert client.get("/api/v1/partner/categories", headers=_h(key)).status_code == 403
    assert cli.main(["revoke-partner", portal_id, "--firm", "CA-nope"]) == 1


# ------------------------------------------------------------------ key address


def _resolver(*ips):
    def resolve(host, port):
        return [(socket.AF_INET, socket.SOCK_STREAM, 6, "", (ip, port)) for ip in ips]
    return resolve


@pytest.mark.parametrize("url, why", [
    ("http://keys.portal.example/k", "https"),
    ("https://93.184.216.34/k", "IP address"),
    ("https://localhost/k", "domain"),
    ("https://user:pw@keys.portal.example/k", "user"),
    ("https://keys.portal.example/k?x=1", "query"),
])
def test_key_url_shape(url, why):
    with pytest.raises(partner_firms.KeyUrlError, match=why):
        partner_firms.check_key_url(url, resolve=_resolver("93.184.216.34"))


@pytest.mark.parametrize("ip", ["10.0.0.5", "127.0.0.1", "169.254.169.254", "192.168.1.1"])
def test_key_url_must_resolve_to_public_addresses(ip):
    with pytest.raises(partner_firms.KeyUrlError, match="private or local"):
        partner_firms.check_key_url(URL, resolve=_resolver("93.184.216.34", ip))


def test_key_url_accepted():
    assert partner_firms.check_key_url(URL + "/", resolve=_resolver("93.184.216.34")) == URL


def test_set_partner_portal_command(client, monkeypatch):
    from app.services import partner_staff_keys  # noqa: PLC0415

    monkeypatch.setattr(partner_staff_keys, "_get", lambda url: (404, b""))
    partner, _ = create_partner(_db(client), "FirmDesk", "portal", ["tax"])
    monkeypatch.setattr(partner_firms, "resolve_host", _resolver("10.1.2.3"))
    assert cli.main(["set-partner-portal", partner.id, "--key-url", URL]) == 1
    monkeypatch.setattr(partner_firms, "resolve_host", _resolver("93.184.216.34"))
    assert cli.main(["set-partner-portal", partner.id, "--key-url", URL]) == 0
    assert _db(client).get(Partner, partner.id).key_url == URL


# ------------------------------------------------------------------ old portal data


@pytest.mark.connection_required
def test_old_portal_data_moves_to_its_one_firm(client):
    db = _db(client)
    portal, key = create_partner(db, "FirmDesk", "portal", ["tax", "investments"])
    u = make_user(client, "old@example.com")
    tid = _tid(client, u)
    # Before slice 4 the portal acted as one direct partner.
    assert _connect(client, {"X-Tijori-Partner-Key": key}, tid).json()["status"] == "pending"
    conn = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    client.post(f"/api/v1/partners/connections/{conn['id']}/accept", json=CONNECT,
                headers=u["headers"])

    partner_firms.set_portal(db, db.get(Partner, portal.id), URL)
    assert cli.main(["assign-portal-data", portal.id, "--firm-id", "CA-00000008",
                     "--firm-name", "Rao & Co", "--firm-type", "CA"]) == 0
    firm = _firm_rows(client, portal.id)[0]
    moved = _db(client).scalars(select(PartnerConnection)).all()
    assert [c.partner_id for c in moved] == [firm.id]
    # The customer keeps the connection, now with the firm's name.
    conns = client.get("/api/v1/partners/connections", headers=u["headers"]).json()
    assert [(c["partner_name"], c["via"], c["status"]) for c in conns] == [
        ("Rao & Co", "FirmDesk", "active")]
    # And the firm can work with it straight away.
    assert client.get(f"/api/v1/partner/recipients/{tid}/key",
                      headers=_h(key)).status_code == 200


def test_old_data_is_not_given_away_if_another_firm_exists(client):
    portal_id, key = _portal(client)
    client.get("/api/v1/partner/categories", headers=_h(key, firm_id="CA-OTHER"))
    assert cli.main(["assign-portal-data", portal_id, "--firm-id", "CA-00000008",
                     "--firm-name", "Rao & Co", "--firm-type", "CA"]) == 1


def test_assign_needs_a_portal(client):
    partner, _ = create_partner(_db(client), "Builder", "builder", ["property"])
    assert cli.main(["assign-portal-data", partner.id, "--firm-id", "X",
                     "--firm-name", "Rao", "--firm-type", "CA"]) == 1


# ------------------------------------------------------------------ firm types (2026-12-18)

_EVERYTHING = sorted({c for cats in partner_firms.FIRM_KINDS.values() for c in cats})


@pytest.mark.parametrize("kind,expected", [
    ("investment_advisor", ["investments", "savings", "insurance", "bank", "ids"]),
    ("Investment Adviser", ["investments", "savings", "insurance", "bank", "ids"]),
    ("bank", ["bank", "savings", "loans", "ids"]),
    ("nbfc", ["loans", "bank", "property", "vehicles", "ids"]),
    ("estate_agent", ["property", "ids"]),
    ("builder", ["property", "legal", "ids"]),
    ("corporate_hr", ["career", "insurance", "ids"]),
    ("HR", ["career", "insurance", "ids"]),
    ("residential_society", ["property", "utilities", "vehicles", "ids"]),
])
def test_new_firm_types_get_exactly_their_categories(client, kind, expected):
    _, key = _portal(client, categories=_EVERYTHING)
    r = client.get("/api/v1/partner/categories", headers=_h(key, firm_id="X-1", kind=kind))
    assert r.status_code == 200, r.text
    firm = _db(client).scalars(select(Partner).where(Partner.external_id == "X-1")).one()
    assert firm.allowed_categories == expected


def test_every_firm_type_uses_known_categories():
    from app.services.categories import CATEGORY_IDS  # noqa: PLC0415

    for kind, cats in partner_firms.FIRM_KINDS.items():
        assert cats and set(cats) <= set(CATEGORY_IDS), kind
    assert len(partner_firms.FIRM_KINDS) == 14


@pytest.mark.parametrize("kind", ["referral_partner", "affinity_partner", "IA"])
def test_referral_and_affinity_are_not_firm_types(client, kind):
    _, key = _portal(client)
    r = client.get("/api/v1/partner/categories", headers=_h(key, kind=kind))
    assert r.status_code == 400 and "Firm-Type must be one of" in r.json()["detail"]


def test_widening_a_portal_widens_its_firms(client):
    portal_id, key = _portal(client, categories=("tax", "investments"))
    client.get("/api/v1/partner/categories", headers=_h(key, firm_id="B-1", kind="bank"))
    client.get("/api/v1/partner/categories", headers=_h(key, firm_id="C-1", kind="ca"))
    firms = {f.external_id: f for f in _firm_rows(client, portal_id)}
    assert firms["B-1"].allowed_categories == []
    assert cli.main(["update-partner", portal_id, "--categories",
                     "tax", "investments", "bank", "savings"]) == 0
    firms = {f.external_id: f for f in _firm_rows(client, portal_id)}
    assert firms["B-1"].allowed_categories == ["bank", "savings"]
    assert firms["C-1"].allowed_categories == ["tax", "investments", "bank", "savings"]
    # And narrowing takes categories away at once.
    assert cli.main(["update-partner", portal_id, "--categories", "tax"]) == 0
    firms = {f.external_id: f for f in _firm_rows(client, portal_id)}
    assert firms["B-1"].allowed_categories == []
    assert firms["C-1"].allowed_categories == ["tax"]


def test_update_categories_refuses_unknown_and_firm_rows(client):
    portal_id, key = _portal(client)
    assert cli.main(["update-partner", portal_id, "--categories", "tax", "nonsense"]) == 2
    client.get("/api/v1/partner/categories", headers=_h(key))
    firm = _firm_rows(client, portal_id)[0]
    assert cli.main(["update-partner", firm.id, "--categories", "tax"]) == 2
    assert _db(client).get(Partner, portal_id).allowed_categories == [
        "tax", "investments", "legal", "wills"]

