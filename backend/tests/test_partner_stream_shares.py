"""ADR-023 Addendum A2: a customer shares a file over 10 MB with a firm, in
chunks. Real cryptography end to end: the phone seals each chunk with
Tijori stream v1 under shr:<share>|file:<file>|content with a fresh key,
wraps that key to the firm (envelope v2, bound to the same context), and the
firm opens it with its private key. The server stores sealed chunks only."""
from __future__ import annotations

import base64
import os
import sys
import uuid
from pathlib import Path

import pytest
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from sqlalchemy import select

from app.core.config import get_settings
from app.models import PartnerAccessLog, StoredChunk, StoredFileDeletion
from app.services import stream_files
from tests.conftest import make_user
from tests.test_partner_slice3 import Firm, _connected, _file, _share
from tests.test_partner_slice4_sharing import World, _kek, _setup, portal, seal_multi  # noqa: F401
from tests.test_partner_slice4_sharing import _wrap as staff_wrap

sys.path.insert(0, str(Path(__file__).parents[1] / "tools"))
import stream_v1  # noqa: E402
from partner_send import seal_v2  # noqa: E402

MB = 1 << 20


@pytest.fixture(autouse=True)
def _on(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "stream_files", "on")
    monkeypatch.setattr(s, "file_store", "db")
    # "Over 10 MB" becomes "over 1 MB" so tests move a few chunks, not dozens.
    monkeypatch.setattr(s, "attachment_max_bytes", MB)


def _db(client):
    from app.core.db import get_db
    return next(client.app.dependency_overrides[get_db]())


def _b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def _accepts_stream(client, firm: Firm):
    r = client.put("/api/v1/partner/capabilities",
                   json={"file_formats": ["whole-v1", "stream-v1"]}, headers=firm.headers)
    assert r.status_code == 200, r.text


def _ctx(sid: str, fid: str, part: str = "content") -> str:
    return f"shr:{sid}|file:{fid}|{part}"


def _stream_body(sid: str, firm_public: bytes, data: bytes, fid: str | None = None):
    """What the phone does: a fresh key, the file sealed in chunks to this
    share, the key wrapped to the firm under the same context."""
    fid = fid or uuid.uuid4().hex
    dek = AESGCM.generate_key(bit_length=256)
    header, chunks = stream_v1.seal_stream(dek, _ctx(sid, fid), data)
    body = {
        "id": fid, "kind": "document", "mime_type": "application/pdf",
        "size_bytes": len(data),
        "name": seal_v2(b"home-loan-statement.pdf", _ctx(sid, fid, "name"), firm_public),
        "content_key": {"wrapped_dek": seal_v2(b"", _ctx(sid, fid), firm_public,
                                               dek=dek)["wrapped_dek"]},
        "stream_header": _b64(header),
        "chunk_size": MB,
    }
    return fid, chunks, body


def _start(client, u, sid, body):
    return client.post(f"/api/v1/me/partner-shares/{sid}/files/uploads", json=body,
                       headers=u["headers"])


def _put(client, u, sid, fid, n, data):
    return client.put(f"/api/v1/me/partner-shares/{sid}/files/{fid}/chunks/{n}", content=data,
                      headers={**u["headers"], "Content-Type": "application/octet-stream"})


def _complete(client, u, sid, fid):
    return client.post(f"/api/v1/me/partner-shares/{sid}/files/{fid}/complete",
                       headers=u["headers"])


def _send(client, u, sid, body, chunks):
    r = _start(client, u, sid, body)
    assert r.status_code == 201, r.text
    for i, c in enumerate(chunks):
        assert _put(client, u, sid, body["id"], i, c).status_code == 204
    done = _complete(client, u, sid, body["id"])
    assert done.status_code == 200, done.text
    return done.json()


def _firm_dek(firm: Firm, wrapped: str, context: str) -> bytes:
    """The firm opens the file key with its private key."""
    raw = base64.b64decode(wrapped)
    sender, wnonce, body = raw[1:33], raw[33:45], raw[45:]
    aad = f"tijori-v2|wrap|{context}|from:{_b64(sender)}|to:{_b64(firm.public)}"
    return AESGCM(_kek(firm.private, sender)).decrypt(wnonce, body, aad.encode())



def _firm_reads(client, firm: Firm, sid: str, fid: str) -> bytes:
    got = client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).json()
    f = next(x for x in got["files"] if x["id"] == fid)
    assert f["content_format"] == "stream-v1"
    dek = _firm_dek(firm, f["content_key"]["wrapped_dek"], _ctx(sid, fid))
    chunks = []
    for i in range(f["chunk_count"]):
        r = client.get(f"/api/v1/partner/shares/{sid}/files/{fid}/chunks/{i}",
                       headers=firm.headers)
        assert r.status_code == 200, r.text
        assert r.headers["cache-control"] == "no-store"
        chunks.append(r.content)
    return stream_v1.open_stream(dek, _ctx(sid, fid), base64.b64decode(f["stream_header"]),
                                 chunks)


# ------------------------------------------------------------------ capabilities


def test_firms_opt_in_and_customers_see_it(client):
    firm = Firm(client)
    u = _connected(client, firm, "cap@example.com")
    assert client.get("/api/v1/partner/capabilities",
                      headers=firm.headers).json() == {"file_formats": ["whole-v1"]}
    key = client.get(f"/api/v1/partners/{firm.id}/key", headers=u["headers"]).json()
    assert key["file_formats"] == ["whole-v1"]
    # Whole files must stay: small files always go whole.
    r = client.put("/api/v1/partner/capabilities", json={"file_formats": ["stream-v1"]},
                   headers=firm.headers)
    assert r.status_code == 422
    r = client.put("/api/v1/partner/capabilities", json={"file_formats": ["zip"]},
                   headers=firm.headers)
    assert r.status_code == 422
    _accepts_stream(client, firm)
    key = client.get(f"/api/v1/partners/{firm.id}/key", headers=u["headers"]).json()
    assert key["file_formats"] == ["whole-v1", "stream-v1"]


# ------------------------------------------------------------------ end to end


def test_the_firm_opens_a_large_file_the_customer_shared(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "big@example.com")
    sid = uuid.uuid4().hex
    assert _share(client, u, firm, id=sid, files_expected=2).status_code == 201
    small = _file()
    assert client.post(f"/api/v1/me/partner-shares/{sid}/files", json=small,
                       headers=u["headers"]).status_code == 201
    data = os.urandom(2 * MB + 123)
    fid, chunks, body = _stream_body(sid, firm.public, data)
    r = _start(client, u, sid, body)
    assert r.status_code == 201, r.text
    assert r.json() == {"file_id": fid, "chunk_size": MB, "chunk_count": 3, "received": [],
                        "complete": False}
    for i, c in enumerate(chunks):
        assert _put(client, u, sid, fid, i, c).status_code == 204
    # The firm sees nothing until the last file is finished.
    assert client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).status_code == 404
    done = _complete(client, u, sid, fid)
    assert done.status_code == 200, done.text
    assert done.json()["status"] == "active" and done.json()["files_received"] == 2

    got = client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).json()
    by_id = {f["id"]: f for f in got["files"]}
    assert by_id[small["id"]]["content_format"] == "whole-v1"
    assert by_id[small["id"]]["content_key"] is None
    big = by_id[fid]
    assert (big["chunk_size"], big["chunk_count"], big["size_bytes"]) == (MB, 3, len(data))
    name, _ = firm.open(big["name"], _ctx(sid, fid, "name"))
    assert name == b"home-loan-statement.pdf"
    # The whole-file download says where the content is instead.
    meta = client.get(f"/api/v1/partner/shares/{sid}/files/{fid}", headers=firm.headers).json()
    assert meta["content"] is None and meta["content_format"] == "stream-v1"
    assert meta["content_key"] == big["content_key"]
    assert _firm_reads(client, firm, sid, fid) == data

    # The server holds only sealed chunks, never the plaintext.
    stored = b"".join(c.data for c in _db(client).scalars(select(StoredChunk)).all())
    assert data[:4096] not in stored


def test_a_chunk_moved_to_another_share_or_file_does_not_open(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "moved@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    data = os.urandom(MB + 10)
    fid, chunks, body = _stream_body(sid, firm.public, data)
    _send(client, u, sid, body, chunks)
    f = client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).json()["files"][0]
    with pytest.raises(InvalidTag):
        _firm_dek(firm, f["content_key"]["wrapped_dek"], _ctx(uuid.uuid4().hex, fid))
    dek = _firm_dek(firm, f["content_key"]["wrapped_dek"], _ctx(sid, fid))
    with pytest.raises(stream_v1.StreamFileError):
        stream_v1.open_stream(dek, _ctx(sid, uuid.uuid4().hex),
                              base64.b64decode(f["stream_header"]), chunks)
    with pytest.raises(stream_v1.StreamFileError):
        stream_v1.open_stream(dek, _ctx(sid, fid), base64.b64decode(f["stream_header"]),
                              chunks[:1])


def test_fetching_chunk_zero_is_logged_for_the_customer(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "log@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    fid, chunks, body = _stream_body(sid, firm.public, os.urandom(MB + 1))
    _send(client, u, sid, body, chunks)
    client.get(f"/api/v1/partner/shares/{sid}/files/{fid}", headers=firm.headers)
    client.get(f"/api/v1/partner/shares/{sid}/files/{fid}/chunks/1", headers=firm.headers)
    actions = [e.action for e in _db(client).scalars(
        select(PartnerAccessLog).where(PartnerAccessLog.share_id == sid)).all()]
    assert "file_downloaded" not in actions
    client.get(f"/api/v1/partner/shares/{sid}/files/{fid}/chunks/0", headers=firm.headers)
    mine = client.get("/api/v1/me/partner-shares", headers=u["headers"]).json()[0]
    assert [e["file_id"] for e in mine["access_log"]
            if e["action"] == "file_downloaded"] == [fid]


# ------------------------------------------------------------------ the rules


def test_a_firm_that_did_not_opt_in_gets_no_chunked_files(client):
    firm = Firm(client)
    u = _connected(client, firm, "noopt@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    _, _, body = _stream_body(sid, firm.public, os.urandom(MB + 1))
    r = _start(client, u, sid, body)
    assert r.status_code == 409 and "10 MB" in r.json()["detail"]


def test_sizes_and_shape_are_checked(client, monkeypatch):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "sizes@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=3)
    # Small files go whole.
    _, _, body = _stream_body(sid, firm.public, os.urandom(MB))
    assert _start(client, u, sid, body).status_code == 422
    _, _, body = _stream_body(sid, firm.public, os.urandom(MB + 1))
    assert _start(client, u, sid, {**body, "chunk_size": 4096}).status_code == 422
    assert _start(client, u, sid, {**body, "stream_header": _b64(b"x" * 45)}).status_code == 422
    assert _start(client, u, sid, {**body, "mime_type": "text/html"}).status_code == 415
    # A firm share takes wrapped_dek, not staff wraps.
    bad = {**body, "content_key": {"wraps": [{"key_id": "a", "wrapped_dek": _b64(b"x")}]}}
    assert _start(client, u, sid, bad).status_code == 422
    monkeypatch.setattr(get_settings(), "max_file_mb", 1)
    assert _start(client, u, sid, body).status_code == 413


def test_a_share_holds_at_most_the_share_limit(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "share_max_mb", 3)
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "cap1000@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=3)
    _, _, body = _stream_body(sid, firm.public, os.urandom(2 * MB + 1))
    assert _start(client, u, sid, body).status_code == 201
    # Counted as soon as a file starts, whole files included.
    assert client.post(f"/api/v1/me/partner-shares/{sid}/files", json=_file(size=MB),
                       headers=u["headers"]).status_code == 413
    _, _, body = _stream_body(sid, firm.public, os.urandom(MB + 5))
    r = _start(client, u, sid, body)
    assert r.status_code == 413 and "3 MB" in r.json()["detail"]


def test_only_as_many_files_as_expected_even_unfinished(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "count@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    _, _, body = _stream_body(sid, firm.public, os.urandom(MB + 1))
    assert _start(client, u, sid, body).status_code == 201
    r = client.post(f"/api/v1/me/partner-shares/{sid}/files", json=_file(),
                    headers=u["headers"])
    assert r.status_code == 409


def test_chunks_are_checked_and_finishing_needs_all_of_them(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "resume@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    fid, chunks, body = _stream_body(sid, firm.public, os.urandom(2 * MB + 7))
    _start(client, u, sid, body)
    assert _put(client, u, sid, fid, 0, chunks[0][:-1]).status_code == 422
    assert _put(client, u, sid, fid, 3, chunks[2]).status_code == 422
    assert _put(client, u, sid, fid, 0, chunks[0]).status_code == 204
    assert _put(client, u, sid, fid, 2, chunks[2]).status_code == 204
    r = _complete(client, u, sid, fid)
    assert r.status_code == 409 and "[1]" in r.json()["detail"]
    # Starting again (lost answer, app restarted) says what already arrived.
    again = _start(client, u, sid, body)
    assert again.status_code == 201 and again.json()["received"] == [0, 2]
    # The same id with a different file is refused.
    assert _start(client, u, sid, {**body, "size_bytes": body["size_bytes"] + 1}
                  ).status_code == 409
    assert _put(client, u, sid, fid, 1, chunks[1]).status_code == 204
    assert _complete(client, u, sid, fid).status_code == 200
    # Finished: no more chunks; finishing again is a harmless retry.
    assert _put(client, u, sid, fid, 1, chunks[1]).status_code == 409
    assert _complete(client, u, sid, fid).status_code == 200


def test_others_cannot_touch_the_upload_or_read_the_chunks(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "own@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    fid, chunks, body = _stream_body(sid, firm.public, os.urandom(MB + 1))
    _start(client, u, sid, body)
    mallory = make_user(client, "mallory-stream@example.com")
    assert _put(client, mallory, sid, fid, 0, chunks[0]).status_code == 404
    assert _start(client, mallory, sid, body).status_code == 404
    assert _complete(client, mallory, sid, fid).status_code == 404
    for i, c in enumerate(chunks):
        _put(client, u, sid, fid, i, c)
    _complete(client, u, sid, fid)
    other = Firm(client)
    r = client.get(f"/api/v1/partner/shares/{sid}/files/{fid}/chunks/0", headers=other.headers)
    assert r.status_code == 404
    # A customer can't use the firm's chunk address either.
    assert client.get(f"/api/v1/partner/shares/{sid}/files/{fid}/chunks/0",
                      headers=u["headers"]).status_code == 401


def test_switch_off_stops_new_uploads_but_shared_files_still_open(client, monkeypatch):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "switch@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    data = os.urandom(MB + 9)
    fid, chunks, body = _stream_body(sid, firm.public, data)
    _send(client, u, sid, body, chunks)
    monkeypatch.setattr(get_settings(), "stream_files", "off")
    sid2 = uuid.uuid4().hex
    _share(client, u, firm, id=sid2, files_expected=1)
    _, _, body2 = _stream_body(sid2, firm.public, data)
    assert _start(client, u, sid2, body2).status_code == 404
    assert _firm_reads(client, firm, sid, fid) == data


# ------------------------------------------------------------------ clean-up


def test_revoking_removes_the_chunks(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "revoke@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    fid, chunks, body = _stream_body(sid, firm.public, os.urandom(MB + 3))
    _send(client, u, sid, body, chunks)
    r = client.post(f"/api/v1/me/partner-shares/{sid}/revoke",
                    json={"notice_version": "partner-share-1.0"}, headers=u["headers"])
    assert r.status_code == 200, r.text
    assert client.get(f"/api/v1/partner/shares/{sid}/files/{fid}/chunks/0",
                      headers=firm.headers).status_code == 410
    db = _db(client)
    assert len(db.scalars(select(StoredFileDeletion)).all()) == 1
    stream_files.run_upkeep(db)
    assert db.scalars(select(StoredChunk)).all() == []
    assert db.scalars(select(StoredFileDeletion)).all() == []


def test_an_unfinished_share_is_dropped_with_its_chunks(client):
    from datetime import timedelta

    from app.services import partner_shares
    from app.services.partner_inbox import now
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "abandon@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    fid, chunks, body = _stream_body(sid, firm.public, os.urandom(MB + 3))
    _start(client, u, sid, body)
    _put(client, u, sid, fid, 0, chunks[0])
    db = _db(client)
    partner_shares.expire_due(db, at=now() + timedelta(hours=25))
    stream_files.run_upkeep(db)
    assert db.scalars(select(StoredChunk)).all() == []


def test_upkeep_keeps_the_chunks_of_live_shares(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "keep@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    data = os.urandom(MB + 3)
    fid, chunks, body = _stream_body(sid, firm.public, data)
    _send(client, u, sid, body, chunks)
    assert stream_files.run_upkeep(_db(client))["orphans"] == 0
    assert _firm_reads(client, firm, sid, fid) == data


def test_deleting_the_account_queues_the_chunks(client):
    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "gone@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    fid, chunks, body = _stream_body(sid, firm.public, os.urandom(MB + 3))
    _send(client, u, sid, body, chunks)
    r = client.post("/api/v1/me/delete-account", json={"password": "password123", "confirm": "DELETE"},
                    headers=u["headers"])
    assert r.status_code == 200, r.text
    db = _db(client)
    stream_files.run_upkeep(db)
    assert db.scalars(select(StoredChunk)).all() == []


# ------------------------------------------------------------------ portal firms


def test_each_assigned_staff_member_opens_a_large_file(client, portal):  # noqa: F811
    w = World(client, portal)
    r = client.put("/api/v1/partner/capabilities",
                   json={"file_formats": ["whole-v1", "stream-v1"]}, headers=w.h)
    assert r.status_code == 200, r.text
    staff = client.get(f"/api/v1/partners/{w.firm_id}/staff-keys", headers=w.u["headers"])
    assert staff.json()["file_formats"] == ["whole-v1", "stream-v1"]
    keys = w.phone_keys()
    sid, fid = uuid.uuid4().hex, uuid.uuid4().hex
    assert w.share(sid, keys, {"PAN": b"ABCDE1234F"}, files=1).status_code == 201
    data = os.urandom(MB + 77)
    dek = AESGCM.generate_key(bit_length=256)
    header, chunks = stream_v1.seal_stream(dek, _ctx(sid, fid), data)
    body = {
        "id": fid, "kind": "document", "mime_type": "application/pdf", "size_bytes": len(data),
        "name": seal_multi(b"deed.pdf", _ctx(sid, fid, "name"), w.customer_key, keys),
        "content_key": {"wraps": [
            {"key_id": k, "wrapped_dek": staff_wrap(dek, _ctx(sid, fid), w.customer_key, pub)}
            for k, pub in sorted(keys.items())]},
        "stream_header": _b64(header), "chunk_size": MB,
    }
    # One wrapped_dek for the whole firm is refused.
    single = {**body, "content_key": {"wrapped_dek": body["content_key"]["wraps"][0][
        "wrapped_dek"]}}
    assert _start(client, w.u, sid, single).status_code == 422
    # A wrap missing for one staff member is refused.
    short = {**body, "content_key": {"wraps": body["content_key"]["wraps"][1:]}}
    assert _start(client, w.u, sid, short).status_code == 422
    _send(client, w.u, sid, body, chunks)

    got = client.get(f"/api/v1/partner/shares/{sid}", headers=w.h).json()
    f = got["files"][0]
    sealed = [client.get(f"/api/v1/partner/shares/{sid}/files/{fid}/chunks/{i}",
                         headers=w.h).content for i in range(f["chunk_count"])]
    for s in portal.staff:
        wrap = next(x for x in f["content_key"]["wraps"] if x["key_id"] == s.key_id)
        raw = base64.b64decode(wrap["wrapped_dek"])
        aad = (f"tijori-v2|wrap|{_ctx(sid, fid)}|from:{_b64(raw[1:33])}"
               f"|to:{_b64(s.public)}")
        their_dek = AESGCM(_kek(s.private, raw[1:33])).decrypt(raw[33:45], raw[45:],
                                                                aad.encode())
        assert stream_v1.open_stream(their_dek, _ctx(sid, fid),
                                     base64.b64decode(f["stream_header"]), sealed) == data


def test_a_portal_firm_without_its_own_list_uses_the_portals(client, portal):  # noqa: F811
    from app.models import Partner
    w = World(client, portal)
    db = _db(client)
    firm = db.get(Partner, w.firm_id)
    db.get(Partner, firm.parent_id).file_formats = ["whole-v1", "stream-v1"]
    db.commit()
    assert client.get("/api/v1/partner/capabilities",
                      headers=w.h).json()["file_formats"] == ["whole-v1", "stream-v1"]


def test_whole_file_shares_still_work_unchanged(client):
    """A firm that never opted in sees exactly what it saw before."""
    firm = Firm(client)
    u = _connected(client, firm, "whole@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1)
    f = _file()
    assert client.post(f"/api/v1/me/partner-shares/{sid}/files", json=f,
                       headers=u["headers"]).status_code == 201
    got = client.get(f"/api/v1/partner/shares/{sid}/files/{f['id']}",
                     headers=firm.headers).json()
    assert got["content"]["ciphertext"] == f["content"]["ciphertext"]
    assert got["content_format"] == "whole-v1"


# ------------------------------------------------------------------ the partner tool


def test_the_partner_tool_downloads_and_opens_a_large_share(client, tmp_path, monkeypatch):
    """tools/partner_send.py fetch-share, the sample code partners get, opens
    whole and large files with only the firm's private key."""
    import partner_send
    from cryptography.hazmat.primitives import serialization
    from starlette.testclient import TestClient

    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "tool@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1, fields=[
        {"field_key": "PAN",
         **seal_v2(b"ABCDE1234F", f"shr:{sid}|fld:PAN", firm.public)},
    ])
    data = os.urandom(2 * MB + 50)
    fid, chunks, body = _stream_body(sid, firm.public, data)
    _send(client, u, sid, body, chunks)

    key_file = tmp_path / "firm.key"
    key_file.write_bytes(firm.private.private_bytes(
        serialization.Encoding.Raw, serialization.PrivateFormat.Raw,
        serialization.NoEncryption()))
    monkeypatch.setattr(partner_send, "_client", lambda base: TestClient(
        client.app, base_url="http://testserver/api/v1", headers=firm.headers))
    # Fields are sealed by the customer's account key in the app; here the
    # test sealed them with a throwaway key, so only the file is checked.
    share = client.get(f"/api/v1/partner/shares/{sid}", headers=firm.headers).json()
    monkeypatch.setattr(partner_send, "open_v2", _open_any_sender(partner_send.open_v2))
    monkeypatch.setattr(partner_send, "unwrap_v2", _unwrap_any_sender(partner_send.unwrap_v2))
    assert share["files"][0]["content_format"] == "stream-v1"
    out = tmp_path / "received"
    assert partner_send.fetch_share("http://testserver", sid, str(key_file), str(out)) == 0
    assert (out / "home-loan-statement.pdf").read_bytes() == data
    assert not list(out.glob("*.part"))


def _unwrap_any_sender(real):
    def unwrap(wrapped, context, private, expected_sender):
        sender = base64.b64decode(wrapped)[1:33]
        return real(wrapped, context, private, sender)
    return unwrap


def _open_any_sender(real):
    def open_(sealed, context, private, expected_sender, key_id=None):
        wrapped = sealed.get("wrapped_dek") or sealed["wraps"][0]["wrapped_dek"]
        return real(sealed, context, private, base64.b64decode(wrapped)[1:33], key_id)
    return open_


def test_the_partner_tool_reads_raw_and_hex_key_files(tmp_path):
    import partner_send

    key = b"\n" + os.urandom(30) + b" "  # starts and ends with "space" bytes
    for name, content in (("raw.key", key), ("hex.key", key.hex().encode() + b"\r\n"),
                          ("spaced.key", b"  " + key.hex().upper().encode() + b"\n")):
        path = tmp_path / name
        path.write_bytes(content)
        assert partner_send.read_private_key(str(path)) == key
    for content in (key[:31], key + b"\n", b"z" * 64):
        path = tmp_path / "bad.key"
        path.write_bytes(content)
        with pytest.raises(ValueError, match="32-byte private key"):
            partner_send.read_private_key(str(path))


def test_the_partner_tool_keeps_nothing_of_a_broken_file(client, tmp_path, monkeypatch):
    import partner_send
    from cryptography.hazmat.primitives import serialization
    from starlette.testclient import TestClient

    firm = Firm(client)
    _accepts_stream(client, firm)
    u = _connected(client, firm, "broken@example.com")
    sid = uuid.uuid4().hex
    _share(client, u, firm, id=sid, files_expected=1, fields=[])
    fid, chunks, body = _stream_body(sid, firm.public, os.urandom(2 * MB + 50))
    # The server (or anyone in between) swaps two chunks.
    _send(client, u, sid, body, [chunks[1], chunks[0], chunks[2]])
    key_file = tmp_path / "firm.key"
    key_file.write_bytes(firm.private.private_bytes(
        serialization.Encoding.Raw, serialization.PrivateFormat.Raw,
        serialization.NoEncryption()))
    monkeypatch.setattr(partner_send, "_client", lambda base: TestClient(
        client.app, base_url="http://testserver/api/v1", headers=firm.headers))
    monkeypatch.setattr(partner_send, "open_v2", _open_any_sender(partner_send.open_v2))
    monkeypatch.setattr(partner_send, "unwrap_v2", _unwrap_any_sender(partner_send.unwrap_v2))
    out = tmp_path / "received"
    with pytest.raises(stream_v1.StreamFileError):
        partner_send.fetch_share("http://testserver", sid, str(key_file), str(out))
    assert list(out.iterdir()) == []
