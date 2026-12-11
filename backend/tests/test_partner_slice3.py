"""ADR-017 slice 3: customer-to-partner sharing with one firm key, and
partner requests."""
from __future__ import annotations

import base64
import os
import sys
import uuid
from datetime import date, timedelta
from pathlib import Path

import pytest
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from sqlalchemy import select

from app import cli
from app.api import deliveries as deliveries_api
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    ConsentLedger,
    Partner,
    PartnerAccessLog,
    PartnerRequest,
    PartnerShare,
    PartnerShareFile,
)
from app.services import partner_shares
from app.services.partner_inbox import now
from app.services.partners import create_partner
from tests.conftest import make_user

sys.path.insert(0, str(Path(__file__).parents[1] / "tools"))
from partner_send import _e, seal_v2  # noqa: E402

CONNECT = {
    "notice_version": "partner-connect-1.0",
    "notice_hash": "eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead",
}
SHARE_NOTICE = {
    "notice_version": "partner-share-1.0",
    "notice_hash": "7350de16d9648ed0c7557c38637a88d6ef49eb5cec4516a5360c956245c813d2",
}
_ITR = {"category_code": "0019", "subtype_code": "0019-00001"}


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


@pytest.fixture(autouse=True)
def _partner_api_on(monkeypatch):
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "on")


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def _sealed(n: int = 40) -> dict:
    return {
        "ciphertext": _b64(os.urandom(n)),
        "nonce": _b64(os.urandom(12)),
        "wrapped_dek": _b64(b"\x02" + os.urandom(92)),
    }


class Firm:
    """A partner with its own X25519 key pair (the private key stays here)."""

    def __init__(self, client, categories=("tax", "investments"), confirm=True):
        partner, key = create_partner(_db(client), "ABC & Co.", "ca", list(categories))
        self.id = partner.id
        self.headers = {"X-Tijori-Partner-Key": key}
        self.private = X25519PrivateKey.generate()
        self.public = self.private.public_key().public_bytes(
            serialization.Encoding.Raw, serialization.PublicFormat.Raw)
        r = client.put("/api/v1/partner/key", json={"public_key": _b64(self.public)},
                       headers=self.headers)
        assert r.status_code == 200, r.text
        assert r.json()["status"] == "unconfirmed"
        if confirm:
            assert cli.main(["confirm-partner-key", self.id,
                             "--public-key", _b64(self.public)]) == 0

    def open(self, sealed: dict, context: str) -> tuple[bytes, bytes]:
        """(plaintext, sender public key) of a value sealed to this firm."""
        raw = base64.b64decode(sealed["wrapped_dek"])
        assert raw[0] == 2 and len(raw) == 93
        sender, wnonce, body = raw[1:33], raw[33:45], raw[45:]
        shared = self.private.exchange(X25519PublicKey.from_public_bytes(sender))
        kek = HKDF(algorithm=hashes.SHA256(), length=32, salt=b"tijori",
                   info=b"tijori-dek-wrap-v2").derive(shared)
        aad = f"tijori-v2|wrap|{context}|from:{_b64(sender)}|to:{_b64(self.public)}"
        dek = AESGCM(kek).decrypt(wnonce, body, aad.encode())
        data = AESGCM(dek).decrypt(base64.b64decode(sealed["nonce"]),
                                   base64.b64decode(sealed["ciphertext"]),
                                   f"tijori-v2|data|{context}".encode())
        return data, sender


def _connected(client, firm: Firm, email: str):
    u = make_user(client, email)
    tid = client.get("/api/v1/me/tijori-id", headers=u["headers"]).json()["tijori_id"]
    assert client.post("/api/v1/partner/connections", json={"tijori_id": tid},
                       headers=firm.headers).json()["status"] == "pending"
    conn = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    r = client.post(f"/api/v1/partners/connections/{conn['id']}/accept", json=CONNECT,
                    headers=u["headers"])
    assert r.status_code == 200, r.text
    u["tid"] = tid
    return u


def _share_body(firm: Firm, **over) -> dict:
    sid = over.pop("id", uuid.uuid4().hex)
    body = {
        "id": sid,
        "partner_id": firm.id,
        "firm_public_key": _b64(firm.public),
        "firm_key_version": 1,
        "category": "tax",
        "purpose": "itr_filing",
        "fields": [{"field_key": "PAN", **_sealed()}],
        **SHARE_NOTICE,
    }
    body.update(over)
    return body


def _share(client, u, firm, **over):
    return client.post("/api/v1/me/partner-shares", json=_share_body(firm, **over),
                       headers=u["headers"])


def _file(size=100, fid=None) -> dict:
    return {
        "id": fid or uuid.uuid4().hex,
        "kind": "document",
        "mime_type": "application/pdf",
        "size_bytes": size,
        "name": _sealed(30),
        "content": _sealed(size + 16),
    }


def _request_body(u, **over) -> dict:
    body = {
        "id": uuid.uuid4().hex,
        "tijori_id": u["tid"],
        "purpose": "itr_filing",
        "items": [{"id": "1", **_ITR, "name": _sealed()},
                  {"id": "2", "category_code": "0019", "subtype_code": "0019-00002",
                   "name": _sealed()}],
        "due_date": (date.today() + timedelta(days=14)).isoformat(),
        "reason": _sealed(),
    }
    body.update(over)
    return body


# ------------------------------------------------------------------ the switch


def test_everything_is_hidden_while_the_switch_is_off(client, monkeypatch):
    firm = Firm(client)
    u = _connected(client, firm, "s3.off@example.com")
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "off")
    assert client.get("/api/v1/partner/key", headers=firm.headers).status_code == 404
    assert client.get("/api/v1/partner/shares", headers=firm.headers).status_code == 404
    assert _share(client, u, firm).status_code == 404
    assert client.get("/api/v1/me/partner-requests", headers=u["headers"]).status_code == 404


# ------------------------------------------------------------------ firm key


def test_firm_key_registration_and_confirmation(client):
    firm = Firm(client, confirm=False)
    r = client.get("/api/v1/partner/key", headers=firm.headers).json()
    assert r == {"public_key": _b64(firm.public), "key_version": 1, "status": "unconfirmed"}
    # Not a 32-byte key.
    assert client.put("/api/v1/partner/key", json={"public_key": _b64(b"x" * 16)},
                      headers=firm.headers).status_code == 422
    # The operator must type the same key the firm registered.
    assert cli.main(["confirm-partner-key", firm.id,
                     "--public-key", _b64(os.urandom(32))]) == 1
    assert cli.main(["confirm-partner-key", firm.id, "--public-key", "not base64!"]) == 1
    assert cli.main(["confirm-partner-key", firm.id, "--public-key", _b64(firm.public)]) == 0
    assert client.get("/api/v1/partner/key", headers=firm.headers).json()["status"] == "confirmed"
    # Registering the same key again changes nothing.
    r = client.put("/api/v1/partner/key", json={"public_key": _b64(firm.public)},
                   headers=firm.headers).json()
    assert r["status"] == "confirmed" and r["key_version"] == 1


def _audit_types(client) -> list[str]:
    from app.models import AuditEvent  # noqa: PLC0415

    return [e.type for e in _db(client).scalars(select(AuditEvent)).all()]


def test_staging_autoconfirm_confirms_a_new_key(client, monkeypatch):
    from app.models import AuditEvent  # noqa: PLC0415

    monkeypatch.setattr(deliveries_api.settings, "partner_key_autoconfirm", True)
    monkeypatch.setattr(deliveries_api.settings, "environment", "staging")
    partner, key = create_partner(_db(client), "Sharma and Associates", "ca", ["tax"])
    headers = {"X-Tijori-Partner-Key": key}
    public = _b64(X25519PrivateKey.generate().public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw))
    r = client.put("/api/v1/partner/key", json={"public_key": public}, headers=headers)
    assert r.json() == {"public_key": public, "key_version": 1, "status": "confirmed"}
    event = _db(client).scalars(select(AuditEvent).where(
        AuditEvent.type == "partner.key_auto_confirmed")).one()
    assert event.detail == {"partner_id": partner.id, "key_version": 1,
                            "environment": "staging"}


def test_staging_autoconfirm_still_warns_phones_about_a_changed_key(client, monkeypatch):
    firm = Firm(client)
    u = _connected(client, firm, "s3.autoconfirm.change@example.com")
    pinned = _b64(firm.public)
    monkeypatch.setattr(deliveries_api.settings, "partner_key_autoconfirm", True)
    other = _b64(X25519PrivateKey.generate().public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw))
    r = client.put("/api/v1/partner/key", json={"public_key": other},
                   headers=firm.headers).json()
    assert r["status"] == "confirmed" and r["key_version"] == 2
    # The phone pinned version 1: refused until the customer accepts the change.
    r = _share(client, u, firm, firm_public_key=pinned, firm_key_version=1)
    assert r.status_code == 409


def test_staging_autoconfirm_does_not_help_a_suspended_firm(client, monkeypatch):
    firm = Firm(client, confirm=False)
    monkeypatch.setattr(deliveries_api.settings, "partner_key_autoconfirm", True)
    db = _db(client)
    db.get(Partner, firm.id).status = "revoked"
    db.commit()
    r = client.put("/api/v1/partner/key", json={"public_key": _b64(firm.public)},
                   headers=firm.headers)
    assert r.status_code == 401


def test_staging_autoconfirm_confirms_a_key_already_waiting(client, monkeypatch):
    firm = Firm(client, confirm=False)  # registered while the setting was off
    monkeypatch.setattr(deliveries_api.settings, "partner_key_autoconfirm", True)
    r = client.put("/api/v1/partner/key", json={"public_key": _b64(firm.public)},
                   headers=firm.headers).json()
    assert r["status"] == "confirmed" and r["key_version"] == 1
    u = _connected(client, firm, "s3.autoconfirm@example.com")
    assert _share(client, u, firm).status_code == 201


def test_without_autoconfirm_a_new_key_waits(client):
    assert deliveries_api.settings.partner_key_autoconfirm is False
    firm = Firm(client, confirm=False)  # asserts "unconfirmed"
    r = client.put("/api/v1/partner/key", json={"public_key": _b64(firm.public)},
                   headers=firm.headers).json()
    assert r["status"] == "unconfirmed"
    assert "partner.key_auto_confirmed" not in _audit_types(client)


def test_customer_can_share_only_to_a_confirmed_key(client):
    firm = Firm(client, confirm=False)
    u = _connected(client, firm, "s3.unconfirmed@example.com")
    key = client.get(f"/api/v1/partners/{firm.id}/key", headers=u["headers"]).json()
    assert key["status"] == "unconfirmed"
    r = _share(client, u, firm)
    assert r.status_code == 409 and "can't receive" in r.json()["detail"]


def test_a_new_firm_key_stops_sharing_until_confirmed(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.newkey@example.com")
    pinned = _b64(firm.public)
    new_key = X25519PrivateKey.generate().public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    r = client.put("/api/v1/partner/key", json={"public_key": _b64(new_key)},
                   headers=firm.headers).json()
    assert r["status"] == "unconfirmed" and r["key_version"] == 2
    # The phone still has the old key pinned: refused.
    assert _share(client, u, firm, firm_public_key=pinned).status_code == 409
    assert cli.main(["confirm-partner-key", firm.id, "--public-key", _b64(new_key)]) == 0
    # Pinned old key, current version: refused as a key change.
    r = _share(client, u, firm, firm_public_key=pinned, firm_key_version=2)
    assert r.status_code == 409 and r.json()["detail"] == "the partner's key changed"
    # After the customer accepts the new key.
    assert _share(client, u, firm, firm_public_key=_b64(new_key),
                  firm_key_version=2).status_code == 201


def test_key_is_only_shown_to_connected_customers(client):
    firm = Firm(client)
    stranger = make_user(client, "s3.stranger@example.com")
    assert client.get(f"/api/v1/partners/{firm.id}/key",
                      headers=stranger["headers"]).status_code == 404


# ------------------------------------------------------------------ sharing


def test_end_to_end_the_firm_opens_what_the_customer_shared(client):
    """The phone encrypts with the customer's key as sender, bound to the
    share; the firm opens it with its private key."""
    firm = Firm(client)
    u = _connected(client, firm, "s3.e2e@example.com")
    customer = X25519PrivateKey.generate()
    customer_seed = customer.private_bytes(serialization.Encoding.Raw,
                                           serialization.PrivateFormat.Raw,
                                           serialization.NoEncryption())
    customer_pub = customer.public_key().public_bytes(serialization.Encoding.Raw,
                                                      serialization.PublicFormat.Raw)
    sid, fid = uuid.uuid4().hex, uuid.uuid4().hex
    field_ctx = f"shr:{_e(sid)}|fld:{_e('PAN number')}"
    pdf = b"%PDF-1.4 form 16"
    share = _share(client, u, firm, id=sid, files_expected=1, fields=[
        {"field_key": "PAN number",
         **seal_v2(b"ABCDE1234F", field_ctx, firm.public, ephemeral_seed=customer_seed)},
    ])
    assert share.status_code == 201, share.text
    assert share.json()["status"] == "uploading"
    # Invisible to the firm until the file arrives.
    assert client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).status_code == 404
    up = client.post(f"/api/v1/me/partner-shares/{sid}/files", headers=u["headers"], json={
        "id": fid, "kind": "document", "mime_type": "application/pdf", "size_bytes": len(pdf),
        "name": seal_v2(b"form16.pdf", f"shr:{sid}|file:{fid}|name", firm.public,
                        ephemeral_seed=customer_seed),
        "content": seal_v2(pdf, f"shr:{sid}|file:{fid}|content", firm.public,
                           ephemeral_seed=customer_seed),
    })
    assert up.status_code == 201, up.text
    assert up.json()["status"] == "active"

    listed = client.get("/api/v1/partner/shares", headers=firm.headers).json()
    assert [s["id"] for s in listed] == [sid]
    assert listed[0]["category_code"] == "0019" and listed[0]["tijori_id"] == u["tid"]
    got = client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).json()
    value, sender = firm.open(got["fields"][0], field_ctx)
    assert value == b"ABCDE1234F" and sender == customer_pub
    name, _ = firm.open(got["files"][0]["name"], f"shr:{sid}|file:{fid}|name")
    assert name == b"form16.pdf"
    content = client.get(f"/api/v1/partner/shares/{sid}/files/{fid}",
                         headers=firm.headers).json()["content"]
    assert firm.open(content, f"shr:{sid}|file:{fid}|content")[0] == pdf
    # Moved to another place, it doesn't open.
    with pytest.raises(InvalidTag):
        firm.open(got["fields"][0], f"shr:{uuid.uuid4().hex}|fld:PAN%20number")


def test_every_fetch_is_logged_for_the_customer(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.log@example.com")
    sid = _share(client, u, firm, files_expected=1).json()["id"]
    f = _file()
    client.post(f"/api/v1/me/partner-shares/{sid}/files", json=f, headers=u["headers"])
    client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers)
    client.get(f"/api/v1/partner/shares/{sid}/files/{f['id']}", headers=firm.headers)
    mine = client.get("/api/v1/me/partner-shares", headers=u["headers"]).json()[0]
    assert sorted(e["action"] for e in mine["access_log"]) == ["file_downloaded", "opened"]
    assert {e["file_id"] for e in mine["access_log"]} == {None, f["id"]}


def test_share_records_consent_in_the_same_transaction(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.consent@example.com")
    sid = _share(client, u, firm).json()["id"]
    rows = _db(client).scalars(select(ConsentLedger).where(
        ConsentLedger.purpose == "partner_share")).all()
    assert [(r.action, r.share_grant_id, r.data_categories) for r in rows] == [
        ("granted", sid, ["tax"])]
    # A wrong fingerprint for the notice: refused, and nothing is saved.
    bad_id = uuid.uuid4().hex
    bad = _share(client, u, firm, id=bad_id, notice_hash="0" * 64)
    assert bad.status_code in (400, 422), bad.text
    assert _db(client).get(PartnerShare, bad_id) is None
    assert len(client.get("/api/v1/me/partner-shares", headers=u["headers"]).json()) == 1


def test_share_rules(client):
    firm = Firm(client, categories=("tax",))
    u = _connected(client, firm, "s3.rules@example.com")
    assert _share(client, u, firm, category="property").status_code == 403
    assert _share(client, u, firm, fields=[], files_expected=0).status_code == 422
    assert _share(client, u, firm, files_expected=11).status_code == 422
    many = [{"field_key": f"f{i}", **_sealed()} for i in range(41)]
    assert _share(client, u, firm, fields=many).status_code == 422
    twice = [{"field_key": "PAN", **_sealed()}, {"field_key": "PAN", **_sealed()}]
    assert _share(client, u, firm, fields=twice).status_code == 422
    assert _share(client, u, firm, access_days=45).status_code == 422
    assert _share(client, u, firm, request_item_ids=["1"]).status_code == 422
    # Default 30 days.
    s = _share(client, u, firm).json()
    assert s["access_days"] == 30
    # A retry with the same id returns the same share.
    again = _share(client, u, firm, id=s["id"])
    assert again.status_code == 201 and again.json()["id"] == s["id"]


def test_files_are_checked(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.files@example.com")
    sid = _share(client, u, firm, files_expected=1).json()["id"]
    url = f"/api/v1/me/partner-shares/{sid}/files"
    bad_size = _file()
    bad_size["size_bytes"] = 5
    assert client.post(url, json=bad_size, headers=u["headers"]).status_code == 422
    exe = {**_file(), "mime_type": "application/x-msdownload"}
    assert client.post(url, json=exe, headers=u["headers"]).status_code == 415
    f = _file()
    assert client.post(url, json=f, headers=u["headers"]).status_code == 201
    # A retry of the same file is fine; another one is too many.
    assert client.post(url, json=f, headers=u["headers"]).status_code == 201
    assert client.post(url, json=_file(), headers=u["headers"]).status_code == 409


def test_other_customers_and_firms_cant_see_a_share(client):
    firm = Firm(client)
    other_firm = Firm(client)
    u = _connected(client, firm, "s3.private@example.com")
    v = make_user(client, "s3.someone@example.com")
    sid = _share(client, u, firm).json()["id"]
    assert client.get(f"/api/v1/partner/shares/{sid}",
                      headers=other_firm.headers).status_code == 404
    assert client.get("/api/v1/partner/shares", headers=other_firm.headers).json() == []
    assert client.post(f"/api/v1/me/partner-shares/{sid}/revoke", json=SHARE_NOTICE,
                       headers=v["headers"]).status_code == 404


def test_revoke_erases_the_items_and_answers_410(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.revoke@example.com")
    sid = _share(client, u, firm, files_expected=1).json()["id"]
    client.post(f"/api/v1/me/partner-shares/{sid}/files", json=_file(), headers=u["headers"])
    r = client.post(f"/api/v1/me/partner-shares/{sid}/revoke", json=SHARE_NOTICE,
                    headers=u["headers"])
    assert r.status_code == 200 and r.json()["status"] == "revoked"
    assert client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).status_code == 410
    db = _db(client)
    assert db.get(PartnerShare, sid).fields == []
    assert db.scalars(select(PartnerShareFile).where(
        PartnerShareFile.share_id == sid)).all() == []
    actions = [r.action for r in db.scalars(select(ConsentLedger).where(
        ConsentLedger.share_grant_id == sid).order_by(ConsentLedger.seq)).all()]
    assert actions == ["granted", "withdrawn"]
    assert client.post(f"/api/v1/me/partner-shares/{sid}/revoke", json=SHARE_NOTICE,
                       headers=u["headers"]).status_code == 409


def test_shares_expire_after_their_access_period(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.expiry@example.com")
    sid = _share(client, u, firm, access_days=7).json()["id"]
    stuck = _share(client, u, firm, files_expected=1).json()["id"]  # never finishes
    db = _db(client)
    result = partner_shares.run_upkeep(db, at=now() + timedelta(days=7, minutes=1))
    assert result["expired"] == 1 and result["abandoned"] == 1
    assert db.get(PartnerShare, sid).status == "expired"
    assert db.get(PartnerShare, stuck).status == "abandoned"
    assert client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).status_code == 410
    # The firm never saw the dropped one: it stays missing, not "ended".
    assert client.get(f"/api/v1/partner/shares/{stuck}", headers=firm.headers).status_code == 404


def test_disconnect_block_and_revoked_firm_end_shares(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.disconnect@example.com")
    sid = _share(client, u, firm).json()["id"]
    rid = client.post("/api/v1/partner/requests", json=_request_body(u),
                      headers=firm.headers).json()["id"]
    conn = client.get("/api/v1/partners/connections", headers=u["headers"]).json()[0]
    client.post(f"/api/v1/partners/connections/{conn['id']}/disconnect", json=CONNECT,
                headers=u["headers"])
    db = _db(client)
    assert db.get(PartnerShare, sid).status == "revoked"
    assert db.get(PartnerRequest, rid).status == "withdrawn"
    # No longer connected: can't share.
    assert _share(client, u, firm).status_code == 403

    firm2 = Firm(client)
    v = _connected(client, firm2, "s3.revoked@example.com")
    sid2 = _share(client, v, firm2).json()["id"]
    assert cli.main(["revoke-partner", firm2.id]) == 0
    assert _db(client).get(PartnerShare, sid2).status == "revoked"
    assert client.get("/api/v1/partner/shares", headers=firm2.headers).status_code == 401


# ------------------------------------------------------------------ requests


def test_request_and_answer_it(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.request@example.com")
    r = client.post("/api/v1/partner/requests", json=_request_body(u), headers=firm.headers)
    assert r.status_code == 201, r.text
    req = r.json()
    assert req["status"] == "open" and [i["status"] for i in req["items"]] == ["open", "open"]

    mine = client.get("/api/v1/me/partner-requests", headers=u["headers"]).json()[0]
    assert mine["partner_name"] == "ABC & Co."
    assert mine["items"][0]["subtype"] == "Income Tax Return (ITR)"
    assert mine["items"][0]["name"]["ciphertext"]  # sealed, for the phone to open

    # Share item 1 (with a file), decline item 2.
    sid = _share(client, u, firm, request_id=req["id"], request_item_ids=["1"],
                 files_expected=1).json()["id"]
    # Not answered until the share is complete.
    assert client.get(f"/api/v1/partner/requests/{req['id']}",
                      headers=firm.headers).json()["status"] == "open"
    client.post(f"/api/v1/me/partner-shares/{sid}/files", json=_file(), headers=u["headers"])
    got = client.get(f"/api/v1/partner/requests/{req['id']}", headers=firm.headers).json()
    assert got["status"] == "partly_answered"
    assert [i["status"] for i in got["items"]] == ["shared", "open"]
    # Can't share an answered item again.
    assert _share(client, u, firm, request_id=req["id"],
                  request_item_ids=["1"]).status_code == 409
    d = client.post(f"/api/v1/me/partner-requests/{req['id']}/decline",
                    json={"item_ids": ["2"]}, headers=u["headers"])
    assert d.status_code == 200 and d.json()["status"] == "answered"
    assert client.get(f"/api/v1/partner/shares/{sid}",
                      headers=firm.headers).json()["request_id"] == req["id"]


def test_declining_a_whole_request(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.decline@example.com")
    rid = client.post("/api/v1/partner/requests", json=_request_body(u),
                      headers=firm.headers).json()["id"]
    d = client.post(f"/api/v1/me/partner-requests/{rid}/decline", json={},
                    headers=u["headers"]).json()
    assert d["status"] == "declined"
    assert client.post(f"/api/v1/me/partner-requests/{rid}/decline", json={},
                       headers=u["headers"]).status_code == 409


def test_request_rules(client):
    firm = Firm(client, categories=("tax",))
    u = _connected(client, firm, "s3.reqrules@example.com")
    post = lambda body: client.post("/api/v1/partner/requests", json=body,  # noqa: E731
                                    headers=firm.headers)
    property_item = [{"id": "1", "category_code": "0004", "subtype_code": "0004-00001",
                      "name": _sealed()}]
    assert post(_request_body(u, items=property_item)).status_code in (403, 422)
    too_many = [{"id": str(i), **_ITR, "name": _sealed()} for i in range(21)]
    assert post(_request_body(u, items=too_many)).status_code == 422
    late = (date.today() + timedelta(days=91)).isoformat()
    assert post(_request_body(u, due_date=late)).status_code == 422
    past = (date.today() - timedelta(days=1)).isoformat()
    assert post(_request_body(u, due_date=past)).status_code == 422
    dup = [{"id": "1", **_ITR, "name": _sealed()}, {"id": "1", **_ITR, "name": _sealed()}]
    assert post(_request_body(u, items=dup)).status_code == 422
    # A retry with the same id returns the same request.
    body = _request_body(u)
    assert post(body).status_code == 201
    assert post(body).json()["id"] == body["id"]
    # At most 5 open requests per firm per customer.
    for _ in range(4):
        assert post(_request_body(u)).status_code == 201
    assert post(_request_body(u)).status_code == 409


def test_requests_need_a_connection_and_respect_pause(client):
    firm = Firm(client)
    u = make_user(client, "s3.noconn@example.com")
    tid = client.get("/api/v1/me/tijori-id", headers=u["headers"]).json()["tijori_id"]
    u["tid"] = tid
    assert client.post("/api/v1/partner/requests", json=_request_body(u),
                       headers=firm.headers).status_code == 403
    v = _connected(client, firm, "s3.paused@example.com")
    client.put("/api/v1/me/tijori-id/pause", json={"paused": True}, headers=v["headers"])
    assert client.post("/api/v1/partner/requests", json=_request_body(v),
                       headers=firm.headers).status_code == 404


def test_requests_expire_30_days_after_the_due_date(client):
    firm = Firm(client)
    u = _connected(client, firm, "s3.reqexpiry@example.com")
    due = date.today() + timedelta(days=2)
    rid = client.post("/api/v1/partner/requests", json=_request_body(u, due_date=due.isoformat()),
                      headers=firm.headers).json()["id"]
    db = _db(client)
    assert partner_shares.run_upkeep(db, at=now() + timedelta(days=31))["requests_expired"] == 0
    assert partner_shares.run_upkeep(db, at=now() + timedelta(days=34))["requests_expired"] == 1
    assert db.get(PartnerRequest, rid).status == "expired"


# ------------------------------------------------------------------ deletion


def test_account_deletion_removes_shares_and_requests(client):
    from app.services.account_deletion import delete_account

    firm = Firm(client)
    u = _connected(client, firm, "s3.delete@example.com")
    sid = _share(client, u, firm, files_expected=1).json()["id"]
    client.post(f"/api/v1/me/partner-shares/{sid}/files", json=_file(), headers=u["headers"])
    client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers)
    client.post("/api/v1/partner/requests", json=_request_body(u), headers=firm.headers)
    from app.models import User

    db = _db(client)
    delete_account(db, db.get(User, u["id"]))
    db = _db(client)
    assert db.scalars(select(PartnerShare).where(PartnerShare.user_id == u["id"])).all() == []
    assert db.scalars(select(PartnerRequest).where(PartnerRequest.user_id == u["id"])).all() == []
    assert db.scalars(select(PartnerAccessLog).where(
        PartnerAccessLog.user_id == u["id"])).all() == []
    assert db.get(Partner, firm.id) is not None
