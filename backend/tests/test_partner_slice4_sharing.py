"""ADR-017 slice 4, step 3: a share sealed to each staff member a firm
behind a portal assigned to the customer (changed 2026-12-17: assigned
staff only, not the whole firm). Real envelope v2 cryptography end to end:
the same wrap as slice 3, made once per assigned staff key; only that staff
member's private key opens their wrap."""
from __future__ import annotations

import base64
import json
import os
import uuid

import pytest
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

from app.api import deliveries as deliveries_api
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import PartnerShare
from app.services import partner_firms
from app.services import partner_staff_keys as staff_keys
from app.services.partners import create_partner
from tests.conftest import make_user

CONNECT = {
    "notice_version": "partner-connect-1.0",
    "notice_hash": "eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead",
}
SHARE_NOTICE = {
    "notice_version": "partner-share-1.0",
    "notice_hash": "7350de16d9648ed0c7557c38637a88d6ef49eb5cec4516a5360c956245c813d2",
}
URL = "https://keys.portal.example/tijori/firms"
FIRM = "CA-00000008"


def _b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def _raw(k) -> bytes:
    return k.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def _kek(private, public: bytes) -> bytes:
    shared = private.exchange(X25519PublicKey.from_public_bytes(public))
    return HKDF(algorithm=hashes.SHA256(), length=32, salt=b"tijori",
                info=b"tijori-dek-wrap-v2").derive(shared)


def _wrap(dek: bytes, context: str, sender, to: bytes) -> str:
    """Slice 3's wrap, unchanged: bound to the item and to this recipient."""
    nonce = os.urandom(12)
    aad = f"tijori-v2|wrap|{context}|from:{_b64(_raw(sender))}|to:{_b64(to)}"
    body = AESGCM(_kek(sender, to)).encrypt(nonce, dek, aad.encode())
    return _b64(b"\x02" + _raw(sender) + nonce + body)


def seal_multi(data: bytes, context: str, sender, staff: dict[str, bytes]) -> dict:
    """One value, one fresh key, wrapped once per staff key."""
    dek, nonce = AESGCM.generate_key(bit_length=256), os.urandom(12)
    ct = AESGCM(dek).encrypt(nonce, data, f"tijori-v2|data|{context}".encode())
    return {"ciphertext": _b64(ct), "nonce": _b64(nonce),
            "wraps": [{"key_id": k, "wrapped_dek": _wrap(dek, context, sender, pub)}
                      for k, pub in sorted(staff.items())]}


class Staff:
    def __init__(self, key_id: str):
        self.key_id, self.private = key_id, X25519PrivateKey.generate()
        self.public = _raw(self.private)

    def open(self, sealed: dict, context: str) -> bytes:
        """What this staff member's device does: find its own wrap, open it."""
        wrap = next(w for w in sealed["wraps"] if w["key_id"] == self.key_id)
        return self.open_wrap(sealed, wrap["wrapped_dek"], context)

    def open_wrap(self, sealed: dict, wrapped: str, context: str) -> bytes:
        raw = base64.b64decode(wrapped)
        assert raw[0] == 2 and len(raw) == 93
        sender, wnonce, body = raw[1:33], raw[33:45], raw[45:]
        aad = f"tijori-v2|wrap|{context}|from:{_b64(sender)}|to:{_b64(self.public)}"
        dek = AESGCM(_kek(self.private, sender)).decrypt(wnonce, body, aad.encode())
        return AESGCM(dek).decrypt(base64.b64decode(sealed["nonce"]),
                                   base64.b64decode(sealed["ciphertext"]),
                                   f"tijori-v2|data|{context}".encode())


class FakePortal:
    def __init__(self):
        self.staff: list[Staff] = []
        self.head: str | None = None  # key_id marked "role": "head"

    def get(self, url: str):
        body = {"keys": [{"key_id": s.key_id, "public_key": _b64(s.public), "version": 1,
                          **({"role": "head"} if s.key_id == self.head else {})}
                         for s in self.staff]}
        return 200, json.dumps(body).encode()


@pytest.fixture(autouse=True)
def _setup(monkeypatch):
    limiter.reset()
    monkeypatch.setattr(deliveries_api.settings, "partner_api", "on")
    monkeypatch.setattr(deliveries_api.settings, "partner_firms", "on")
    # The daily new-key limit has its own tests (step 2).
    monkeypatch.setattr(staff_keys.settings, "partner_firm_new_keys_per_day", 20)
    monkeypatch.setattr(partner_firms, "resolve_host", lambda h, p: [(2, 1, 6, "", ("93.184.216.34", p))])
    yield
    limiter.reset()


@pytest.fixture
def portal(monkeypatch):
    fake = FakePortal()
    monkeypatch.setattr(staff_keys, "_get", fake.get)
    return fake


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


class World:
    """A portal, one firm with staff, and a customer connected to it."""

    def __init__(self, client, portal: FakePortal, staff=("priya", "ravi", "asha"),
                 assign=None):
        db = _db(client)
        p, key = create_partner(db, "FirmDesk", "portal", ["tax", "investments"])
        partner_firms.set_portal(db, p, URL)
        self.client, self.portal = client, portal
        self.h = {"X-Tijori-Partner-Key": key, "X-Tijori-Firm-Id": FIRM,
                  "X-Tijori-Firm-Name": "Rao%20%26%20Co", "X-Tijori-Firm-Type": "CA"}
        portal.staff = [Staff(s) for s in staff]
        self.customer_key = X25519PrivateKey.generate()  # the sender's key
        self.u = make_user(client, f"riya-{uuid.uuid4().hex[:6]}@example.com")
        tid = client.get("/api/v1/me/tijori-id", headers=self.u["headers"]).json()["tijori_id"]
        self.tid = tid
        client.post("/api/v1/partner/connections", json={"tijori_id": tid}, headers=self.h)
        conn = client.get("/api/v1/partners/connections", headers=self.u["headers"]).json()[0]
        assert client.post(f"/api/v1/partners/connections/{conn['id']}/accept", json=CONNECT,
                           headers=self.u["headers"]).status_code == 200
        self.firm_id = conn["partner_id"]
        self.refresh()
        wanted = list(staff) if assign is None else list(assign)
        if wanted:
            assert self.assign(wanted).status_code == 200

    def assign(self, key_ids):
        """The portal names the staff this customer's shares go to."""
        return self.client.put(f"/api/v1/partner/firms/self/customers/{self.tid}/staff",
                               json={"key_ids": list(key_ids)}, headers=self.h)

    def refresh(self):
        r = self.client.post("/api/v1/partner/firms/self/keys-changed", headers=self.h)
        assert r.status_code == 202

    def phone_keys(self) -> dict[str, bytes]:
        """What the phone fetches and remembers."""
        r = self.client.get(f"/api/v1/partners/{self.firm_id}/staff-keys",
                            headers=self.u["headers"])
        return {k["key_id"]: base64.b64decode(k["public_key"]) for k in r.json()["keys"]}

    def share(self, sid: str, keys: dict[str, bytes], values: dict[str, bytes],
              files: int = 0, **over):
        body = {
            "id": sid, "partner_id": self.firm_id, "category": "tax",
            "purpose": "itr_filing", "files_expected": files,
            "staff_keys": [{"key_id": k, "public_key": _b64(v)} for k, v in keys.items()],
            "fields": [{"field_key": fk, **seal_multi(v, f"shr:{sid}|fld:{fk}",
                                                       self.customer_key, keys)}
                       for fk, v in values.items()],
            **SHARE_NOTICE,
        }
        body.update(over)
        return self.client.post("/api/v1/me/partner-shares", json=body,
                                headers=self.u["headers"])

    def add_file(self, sid: str, keys: dict[str, bytes], name: bytes, content: bytes):
        fid = uuid.uuid4().hex
        body = {"id": fid, "kind": "document", "mime_type": "application/pdf",
                "size_bytes": len(content),
                "name": seal_multi(name, f"shr:{sid}|file:{fid}|name", self.customer_key, keys),
                "content": seal_multi(content, f"shr:{sid}|file:{fid}|content",
                                      self.customer_key, keys)}
        return fid, self.client.post(f"/api/v1/me/partner-shares/{sid}/files", json=body,
                                     headers=self.u["headers"])


# ------------------------------------------------------------------ the happy path


def test_every_staff_member_opens_the_share(client, portal):
    w = World(client, portal)
    keys = w.phone_keys()
    assert set(keys) == {"priya", "ravi", "asha"}
    sid = uuid.uuid4().hex
    r = w.share(sid, keys, {"PAN": b"ABCDE1234F"}, files=1)
    assert r.status_code == 201, r.text
    fid, r = w.add_file(sid, keys, b"form16.pdf", b"%PDF-1.7 tax")
    assert r.status_code == 201, r.text

    got = client.get(f"/api/v1/partner/shares/{sid}", headers=w.h).json()
    assert {k["key_id"] for k in got["staff_keys"]} == {"priya", "ravi", "asha"}
    field, name = got["fields"][0], got["files"][0]["name"]
    assert "wrapped_dek" not in field and "wrapped_dek" not in name
    content = client.get(f"/api/v1/partner/shares/{sid}/files/{fid}", headers=w.h).json()
    for s in portal.staff:
        assert s.open(field, f"shr:{sid}|fld:PAN") == b"ABCDE1234F"
        assert s.open(name, f"shr:{sid}|file:{fid}|name") == b"form16.pdf"
        assert s.open(content["content"], f"shr:{sid}|file:{fid}|content") == b"%PDF-1.7 tax"


# ------------------------------------------------------------------ the binding


def test_a_wrap_opens_only_for_its_own_staff_key(client, portal):
    w = World(client, portal)
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    assert w.share(sid, keys, {"PAN": b"secret"}).status_code == 201
    field = client.get(f"/api/v1/partner/shares/{sid}", headers=w.h).json()["fields"][0]
    priya, ravi = portal.staff[0], portal.staff[1]
    ravis_wrap = next(x for x in field["wraps"] if x["key_id"] == "ravi")["wrapped_dek"]
    with pytest.raises(InvalidTag):
        priya.open_wrap(field, ravis_wrap, f"shr:{sid}|fld:PAN")
    # Nor in another share or for another field.
    with pytest.raises(InvalidTag):
        ravi.open_wrap(field, ravis_wrap, f"shr:{uuid.uuid4().hex}|fld:PAN")
    with pytest.raises(InvalidTag):
        ravi.open_wrap(field, ravis_wrap, f"shr:{sid}|fld:Aadhaar")


def test_someone_outside_the_firm_opens_nothing(client, portal):
    w = World(client, portal)
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    w.share(sid, keys, {"PAN": b"secret"})
    field = client.get(f"/api/v1/partner/shares/{sid}", headers=w.h).json()["fields"][0]
    outsider = Staff("priya")  # same key_id, different key
    with pytest.raises(InvalidTag):
        outsider.open(field, f"shr:{sid}|fld:PAN")


# ------------------------------------------------------------------ the server's checks


def test_keys_that_changed_since_the_phone_fetched_are_refused(client, portal):
    w = World(client, portal)
    old = w.phone_keys()
    portal.staff = portal.staff[:2] + [Staff("new-joiner")]
    w.refresh()
    r = w.share(uuid.uuid4().hex, old, {"PAN": b"x"})
    assert r.status_code == 409 and "staff keys changed" in r.json()["detail"]
    # With the fresh keys it works.
    assert w.share(uuid.uuid4().hex, w.phone_keys(), {"PAN": b"x"}).status_code == 201


def test_a_missing_wrap_is_refused(client, portal):
    w = World(client, portal)
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    partial = {k: v for k, v in keys.items() if k != "asha"}
    body_field = {"field_key": "PAN", **seal_multi(b"x", f"shr:{sid}|fld:PAN",
                                                   w.customer_key, partial)}
    r = w.share(sid, keys, {}, fields=[body_field])
    assert r.status_code == 422 and "one wrap per staff key" in r.json()["detail"]


def test_a_firm_share_may_not_use_a_single_wrapped_dek(client, portal):
    w = World(client, portal)
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    one = seal_multi(b"x", f"shr:{sid}|fld:PAN", w.customer_key, keys)
    one["wrapped_dek"] = one["wraps"][0]["wrapped_dek"]
    r = w.share(sid, keys, {}, fields=[{"field_key": "PAN", **one}])
    assert r.status_code == 422


def test_a_malformed_wrap_is_refused(client, portal):
    w = World(client, portal)
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    bad = seal_multi(b"x", f"shr:{sid}|fld:PAN", w.customer_key, keys)
    bad["wraps"][0]["wrapped_dek"] = _b64(b"\x01" + os.urandom(92))
    r = w.share(sid, keys, {}, fields=[{"field_key": "PAN", **bad}])
    assert r.status_code == 422 and "envelope v2" in r.json()["detail"]


def test_no_staff_keys_no_share(client, portal):
    w = World(client, portal, staff=())
    r = w.share(uuid.uuid4().hex, {}, {"PAN": b"x"})
    assert r.status_code == 409


def test_a_key_change_during_upload_stops_the_files(client, portal):
    w = World(client, portal)
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    assert w.share(sid, keys, {"PAN": b"x"}, files=2).status_code == 201
    assert w.add_file(sid, keys, b"a.pdf", b"one")[1].status_code == 201
    # Ravi leaves mid-upload: the second file can't go to the old list.
    portal.staff = [s for s in portal.staff if s.key_id != "ravi"]
    w.refresh()
    r = w.add_file(sid, keys, b"b.pdf", b"two")[1]
    assert r.status_code == 409
    assert _db(client).get(PartnerShare, sid).status == "uploading"


# ------------------------------------------------------------------ direct partners


def test_direct_partners_may_not_send_staff_keys(client, portal):
    from tests.test_partner_slice3 import Firm, _connected, _share  # noqa: PLC0415

    firm = Firm(client)
    u = _connected(client, firm, "direct@example.com")
    assert _share(client, u, firm).status_code == 201
    r = _share(client, u, firm, id=uuid.uuid4().hex,
               staff_keys=[{"key_id": "x", "public_key": _b64(b"k" * 32)}])
    assert r.status_code == 422


# ------------------------------------------------------------------ assigned staff only


def test_only_the_assigned_staff_get_a_wrap(client, portal):
    w = World(client, portal, assign=["ravi"])
    keys = w.phone_keys()
    assert set(keys) == {"ravi"}
    sid = uuid.uuid4().hex
    assert w.share(sid, keys, {"PAN": b"ABCDE1234F"}).status_code == 201
    field = client.get(f"/api/v1/partner/shares/{sid}", headers=w.h).json()["fields"][0]
    assert [x["key_id"] for x in field["wraps"]] == ["ravi"]
    ravi, priya = portal.staff[1], portal.staff[0]
    assert ravi.open(field, f"shr:{sid}|fld:PAN") == b"ABCDE1234F"
    with pytest.raises(StopIteration):
        priya.open(field, f"shr:{sid}|fld:PAN")  # no wrap for her at all


def test_sealing_to_the_whole_firm_is_refused_when_one_is_assigned(client, portal):
    w = World(client, portal, assign=["ravi"])
    every = {s.key_id: s.public for s in portal.staff}
    r = w.share(uuid.uuid4().hex, every, {"PAN": b"x"})
    assert r.status_code == 409 and "staff keys changed" in r.json()["detail"]


def test_nobody_assigned_no_share(client, portal):
    w = World(client, portal, assign=[])
    assert w.phone_keys() == {}
    every = {s.key_id: s.public for s in portal.staff}
    assert w.share(uuid.uuid4().hex, every, {"PAN": b"x"}).status_code == 409


def test_reassigning_stops_shares_sealed_to_the_old_staff(client, portal):
    w = World(client, portal, assign=["priya"])
    old = w.phone_keys()
    assert w.assign(["ravi", "asha"]).json()["key_ids"] == ["asha", "ravi"]
    assert w.share(uuid.uuid4().hex, old, {"PAN": b"x"}).status_code == 409
    fresh = w.phone_keys()
    assert set(fresh) == {"ravi", "asha"}
    assert w.share(uuid.uuid4().hex, fresh, {"PAN": b"x"}).status_code == 201


def test_reassigning_during_upload_stops_the_files(client, portal):
    w = World(client, portal, assign=["priya"])
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    assert w.share(sid, keys, {"PAN": b"x"}, files=2).status_code == 201
    assert w.add_file(sid, keys, b"a.pdf", b"one")[1].status_code == 201
    w.assign(["ravi"])
    assert w.add_file(sid, keys, b"b.pdf", b"two")[1].status_code == 409


def test_only_the_firms_own_current_keys_can_be_assigned(client, portal):
    w = World(client, portal)
    for bad in (["mallory"], ["ravi", "ravi"], [], [f"s{i}" for i in range(6)], ["bad id"]):
        assert w.assign(bad).status_code == 422, bad
    # A removed staff member can't be assigned, and drops out of an assignment.
    w.assign(["priya", "ravi"])
    portal.staff = [s for s in portal.staff if s.key_id != "ravi"]
    w.refresh()
    assert w.assign(["ravi"]).status_code == 422
    got = client.get(f"/api/v1/partner/firms/self/customers/{w.tid}/staff", headers=w.h)
    assert got.status_code == 200 and got.json()["key_ids"] == ["priya"]
    assert set(w.phone_keys()) == {"priya"}


def test_assigning_needs_an_active_connection_with_this_firm(client, portal):
    w = World(client, portal)
    stranger = make_user(client, f"meera-{uuid.uuid4().hex[:6]}@example.com")
    tid = client.get("/api/v1/me/tijori-id", headers=stranger["headers"]).json()["tijori_id"]
    path = f"/api/v1/partner/firms/self/customers/{tid}/staff"
    assert client.put(path, json={"key_ids": ["ravi"]}, headers=w.h).status_code == 404
    assert client.get(path, headers=w.h).status_code == 404
    # Another firm behind the same portal can't touch this customer.
    other = {**w.h, "X-Tijori-Firm-Id": "CA-00000009", "X-Tijori-Firm-Name": "Mehta"}
    own = f"/api/v1/partner/firms/self/customers/{w.tid}/staff"
    assert client.put(own, json={"key_ids": ["ravi"]}, headers=other).status_code == 404
    assert client.get(own, headers=other).status_code == 404
    assert client.put(path.replace(tid, "00-00000-00000"), json={"key_ids": ["ravi"]},
                      headers=w.h).status_code == 404


def test_a_direct_partner_has_no_staff_to_assign(client, portal):
    from tests.test_partner_slice3 import Firm, _connected  # noqa: PLC0415

    firm = Firm(client)
    u = _connected(client, firm, "direct.assign@example.com")
    r = client.put(f"/api/v1/partner/firms/self/customers/{u['tid']}/staff",
                   json={"key_ids": ["x"]}, headers=firm.headers)
    assert r.status_code == 400


def test_requests_from_a_portal_firm_say_through_which_portal(client, portal):
    from tests.test_partner_slice3 import _request_body  # noqa: PLC0415

    w = World(client, portal)
    r = client.post("/api/v1/partner/requests", json=_request_body({"tid": w.tid}),
                    headers=w.h)
    assert r.status_code == 201, r.text
    mine = client.get("/api/v1/me/partner-requests", headers=w.u["headers"]).json()[0]
    assert mine["via"] == "FirmDesk" and mine["partner_name"] == "Rao & Co"


# ------------------------------------------------------------------ the firm head (2026-12-18)


def _raw_keys(client, w) -> dict:
    return client.get(f"/api/v1/partners/{w.firm_id}/staff-keys",
                      headers=w.u["headers"]).json()


def test_with_nobody_assigned_the_share_goes_to_the_head_alone(client, portal):
    portal.head = "priya"
    w = World(client, portal, assign=[])
    got = _raw_keys(client, w)
    assert got["to_head"] is True
    assert [(k["key_id"], k["is_head"]) for k in got["keys"]] == [("priya", True)]
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    assert w.share(sid, keys, {"PAN": b"ABCDE1234F"}).status_code == 201
    field = client.get(f"/api/v1/partner/shares/{sid}", headers=w.h).json()["fields"][0]
    assert [x["key_id"] for x in field["wraps"]] == ["priya"]
    assert portal.staff[0].open(field, f"shr:{sid}|fld:PAN") == b"ABCDE1234F"
    with pytest.raises(StopIteration):
        portal.staff[1].open(field, f"shr:{sid}|fld:PAN")


def test_once_staff_is_assigned_the_head_gets_nothing_new(client, portal):
    portal.head = "priya"
    w = World(client, portal, assign=[])
    head_only = w.phone_keys()
    assert w.assign(["ravi"]).status_code == 200
    got = _raw_keys(client, w)
    assert got["to_head"] is False and [k["key_id"] for k in got["keys"]] == ["ravi"]
    # A share still sealed to the head is refused.
    r = w.share(uuid.uuid4().hex, head_only, {"PAN": b"x"})
    assert r.status_code == 409 and "staff keys changed" in r.json()["detail"]
    assert w.share(uuid.uuid4().hex, w.phone_keys(), {"PAN": b"x"}).status_code == 201


def test_no_staff_and_no_head_still_no_share(client, portal):
    w = World(client, portal, assign=[])
    got = _raw_keys(client, w)
    assert got["to_head"] is False and got["keys"] == []
    every = {s.key_id: s.public for s in portal.staff}
    assert w.share(uuid.uuid4().hex, every, {"PAN": b"x"}).status_code == 409


def test_sealing_to_the_whole_firm_is_refused_when_the_head_is_the_recipient(client, portal):
    portal.head = "priya"
    w = World(client, portal, assign=[])
    every = {s.key_id: s.public for s in portal.staff}
    assert w.share(uuid.uuid4().hex, every, {"PAN": b"x"}).status_code == 409


def test_a_new_head_stops_shares_sealed_to_the_old_one(client, portal):
    portal.head = "priya"
    w = World(client, portal, assign=[])
    old = w.phone_keys()
    portal.head = "asha"
    w.refresh()
    assert set(w.phone_keys()) == {"asha"}
    assert w.share(uuid.uuid4().hex, old, {"PAN": b"x"}).status_code == 409


def test_a_head_change_during_upload_stops_the_files(client, portal):
    portal.head = "priya"
    w = World(client, portal, assign=[])
    keys = w.phone_keys()
    sid = uuid.uuid4().hex
    assert w.share(sid, keys, {"PAN": b"x"}, files=2).status_code == 201
    assert w.add_file(sid, keys, b"a.pdf", b"one")[1].status_code == 201
    portal.head = "ravi"
    w.refresh()
    assert w.add_file(sid, keys, b"b.pdf", b"two")[1].status_code == 409


def test_when_all_assigned_staff_leave_the_head_takes_over(client, portal):
    portal.head = "priya"
    w = World(client, portal, assign=["ravi"])
    portal.staff = [s for s in portal.staff if s.key_id != "ravi"]
    w.refresh()
    got = _raw_keys(client, w)
    assert got["to_head"] is True and [k["key_id"] for k in got["keys"]] == ["priya"]


def test_a_share_to_the_head_is_audited(client, portal):
    from app.models import AuditEvent  # noqa: PLC0415
    from sqlalchemy import select  # noqa: PLC0415

    portal.head = "priya"
    w = World(client, portal, assign=[])
    sid = uuid.uuid4().hex
    assert w.share(sid, w.phone_keys(), {"PAN": b"x"}).status_code == 201
    db = _db(client)
    events = db.scalars(select(AuditEvent).where(
        AuditEvent.type == "partner.share_to_head")).all()
    assert [e.detail["share_id"] for e in events] == [sid]
    assert events[0].detail["key_id"] == "priya"
