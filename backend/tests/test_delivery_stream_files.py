"""ADR-023 Addendum B: a firm sends a large file into a customer's inbox,
in chunks. Real cryptography end to end: the firm seals each chunk with
Tijori stream v1 under dlv:<delivery>|file:<file>|content with a fresh key,
wraps that key to the customer (envelope v2, bound to the same context), and
the customer's device opens it. The server stores sealed chunks only."""
from __future__ import annotations

import base64
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from sqlalchemy import select

from app.core.config import get_settings
from app.core.ratelimit import limiter
from app.models import (
    AuditEvent,
    DeliveryAttachment,
    PartnerDelivery,
    PartnerUploadDay,
    StoredChunk,
    StoredFileDeletion,
)
from app.services import partner_inbox, partner_shares, stream_files
from tests.conftest import DeviceCrypto, make_user
from tests.test_partner_slice1 import _db, _deliver, _family, _file, _own_record, _partner, _tijori_id

sys.path.insert(0, str(Path(__file__).parents[1] / "tools"))
import stream_v1  # noqa: E402
from partner_send import file_context, seal_v2  # noqa: E402

MB = 1 << 20


@pytest.fixture(autouse=True)
def _on(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "stream_deliveries", "on")
    monkeypatch.setattr(s, "file_store", "db")
    monkeypatch.setattr(s, "partner_api", "on")
    limiter.reset()


def _b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def _accepts_stream(client, partner):
    r = client.put("/api/v1/partner/capabilities",
                   json={"file_formats": ["whole-v1", "stream-v1"]}, headers=partner)
    assert r.status_code == 200, r.text


def _customer_public(client, partner, tid) -> bytes:
    r = client.get(f"/api/v1/partner/recipients/{tid}/key", headers=partner)
    return base64.b64decode(r.json()["public_key"])


def _stream_body(did: str, customer_public: bytes, data: bytes, fid: str | None = None):
    """What the firm does: a fresh key, the file sealed in chunks to this
    delivery, the key wrapped to the customer under the same context."""
    fid = fid or uuid.uuid4().hex
    ctx = file_context(did, fid, "content")
    dek = AESGCM.generate_key(bit_length=256)
    header, chunks = stream_v1.seal_stream(dek, ctx, data)
    body = {
        "id": fid, "kind": "document", "mime_type": "application/pdf",
        "size_bytes": len(data),
        "name": seal_v2(b"sale-deed.pdf", file_context(did, fid, "name"), customer_public),
        "content_wrapped_dek": seal_v2(b"", ctx, customer_public, dek=dek)["wrapped_dek"],
        "stream_header": _b64(header),
        "chunk_size": MB,
    }
    return fid, chunks, body


def _url(did: str, fid: str | None = None) -> str:
    base = f"/api/v1/partner/deliveries/{did}/files/uploads"
    return base if fid is None else f"{base}/{fid}"


def _put(client, partner, did, fid, n, data):
    return client.put(f"{_url(did, fid)}/chunks/{n}", content=data,
                      headers={**partner, "Content-Type": "application/octet-stream"})


def _send(client, partner, did, body, chunks):
    r = client.post(_url(did), json=body, headers=partner)
    assert r.status_code == 201, r.text
    for i, c in enumerate(chunks):
        assert _put(client, partner, did, body["id"], i, c).status_code == 204
    done = client.post(f"{_url(did, body['id'])}/complete", headers=partner)
    assert done.status_code == 200, done.text
    return done.json()


def _real_user(client, email):
    """A customer whose account key is a real X25519 key, set up the way the
    app does it (the shared test helper uses a stand-in key)."""
    r = client.post("/api/v1/auth/register", json={
        "email": email, "password": "password123", "display_name": email.split("@")[0]})
    assert r.status_code == 201, r.text
    hdr = {"Authorization": f"Bearer {r.json()['access_token']}"}
    key = X25519PrivateKey.generate()
    public = key.public_key().public_bytes(serialization.Encoding.Raw,
                                           serialization.PublicFormat.Raw)
    payload = {**DeviceCrypto().setup_payload(), "account_public_key": _b64(public)}
    assert client.post("/api/v1/crypto/setup", json=payload, headers=hdr).status_code == 201
    return {"headers": hdr, "key": key, "public": public}


def _setup(client, email, files=1):
    u = _real_user(client, email)
    partner = _partner(client)
    tid = _tijori_id(client, u)
    _accepts_stream(client, partner)
    d = _deliver(client, partner, tid, files=files).json()
    return u, partner, d["id"], _customer_public(client, partner, tid)


def _customer_dek(u, wrapped: str, context: str) -> bytes:
    """The customer's device opens the file key with its account key."""
    raw = base64.b64decode(wrapped)
    sender, wnonce, body = raw[1:33], raw[33:45], raw[45:]
    shared = u["key"].exchange(X25519PublicKey.from_public_bytes(sender))
    kek = HKDF(algorithm=hashes.SHA256(), length=32, salt=b"tijori",
               info=b"tijori-dek-wrap-v2").derive(shared)
    aad = f"tijori-v2|wrap|{context}|from:{_b64(sender)}|to:{_b64(u['public'])}"
    return AESGCM(kek).decrypt(wnonce, body, aad.encode())


def _customer_reads(client, u, did, fid) -> bytes:
    inbox = client.get("/api/v1/inbox", headers=u["headers"]).json()
    f = next(x for item in inbox if item["id"] == did for x in item["files"] if x["id"] == fid)
    assert f["content_format"] == "stream-v1"
    ctx = file_context(did, fid, "content")
    dek = _customer_dek(u, f["content_wrapped_dek"], ctx)
    chunks = []
    for i in range(f["chunk_count"]):
        r = client.get(f"/api/v1/inbox/{did}/files/{fid}/chunks/{i}", headers=u["headers"])
        assert r.status_code == 200, r.text
        assert r.headers["cache-control"] == "no-store"
        chunks.append(r.content)
    return stream_v1.open_stream(dek, ctx, base64.b64decode(f["stream_header"]), chunks)


# ------------------------------------------------------------------ switches


def test_switch_off_hides_the_upload_endpoints(client, monkeypatch):
    u, partner, did, pub = _setup(client, "off@example.com")
    monkeypatch.setattr(get_settings(), "stream_deliveries", "off")
    _, _, body = _stream_body(did, pub, b"x" * 100)
    assert client.post(_url(did), json=body, headers=partner).status_code == 404


def test_off_by_default():
    from app.core.config import Settings
    assert Settings().stream_deliveries == "off"
    assert Settings().delivery_inbox_mb == 300 and Settings().partner_daily_mb == 500


def test_a_firm_must_declare_stream_v1(client):
    u = make_user(client, "nodecl@example.com")
    partner = _partner(client)
    tid = _tijori_id(client, u)
    did = _deliver(client, partner, tid, files=1).json()["id"]
    _, _, body = _stream_body(did, _customer_public(client, partner, tid), b"x" * 100)
    r = client.post(_url(did), json=body, headers=partner)
    assert r.status_code == 409 and "capabilities" in r.json()["detail"]


# ------------------------------------------------------------------ end to end


def test_the_customer_opens_a_large_file_the_firm_sent(client):
    u, partner, did, pub = _setup(client, "e2e@example.com")
    data = bytes((i * 7 + 3) & 0xFF for i in range(2 * MB + 500))
    fid, chunks, body = _stream_body(did, pub, data)
    assert len(chunks) == 3

    r = client.post(_url(did), json=body, headers=partner)
    assert r.status_code == 201, r.text
    assert r.json()["chunk_count"] == 3 and r.json()["received"] == []
    # Hidden from the customer until every chunk has arrived.
    for i, c in enumerate(chunks[:2]):
        assert _put(client, partner, did, fid, i, c).status_code == 204
    assert client.get("/api/v1/inbox", headers=u["headers"]).json() == []
    assert client.get(f"/api/v1/partner/deliveries/{did}", headers=partner).json()[
        "files_received"] == 0
    assert _put(client, partner, did, fid, 2, chunks[2]).status_code == 204
    done = client.post(f"{_url(did, fid)}/complete", headers=partner)
    assert done.status_code == 200, done.text
    assert done.json()["status"] == "pending" and done.json()["files_received"] == 1

    assert _customer_reads(client, u, did, fid) == data
    # The server holds only sealed chunks.
    stored = _db(client).scalars(select(StoredChunk)).all()
    assert len(stored) == 3 and all(data[:64] not in c.data for c in stored)
    # The content route points at the chunks instead of carrying content.
    r = client.get(f"/api/v1/inbox/{did}/files/{fid}/content", headers=u["headers"]).json()
    assert r["content"] is None and r["content_format"] == "stream-v1"


def test_opening_chunk_zero_is_logged(client):
    u, partner, did, pub = _setup(client, "log@example.com")
    fid, chunks, body = _stream_body(did, pub, b"y" * (MB + 10))
    _send(client, partner, did, body, chunks)
    client.get(f"/api/v1/inbox/{did}/files/{fid}/chunks/1", headers=u["headers"])
    db = _db(client)
    opened = lambda: db.scalars(select(AuditEvent).where(  # noqa: E731
        AuditEvent.type == "inbox.file_opened")).all()
    assert opened() == []
    client.get(f"/api/v1/inbox/{did}/files/{fid}/chunks/0", headers=u["headers"])
    assert len(opened()) == 1
    started = db.scalars(select(AuditEvent).where(
        AuditEvent.type.in_(["delivery.file_upload_started",
                               "delivery.file_upload_completed"]))).all()
    assert len(started) == 2


def test_a_chunk_moved_to_another_file_does_not_open(client):
    u, partner, did, pub = _setup(client, "moved@example.com", files=2)
    data = b"z" * (MB + 5)
    fid1, chunks1, body1 = _stream_body(did, pub, data)
    fid2, chunks2, body2 = _stream_body(did, pub, data)
    _send(client, partner, did, body1, chunks1)
    # The second file is sent with the first file's chunk 0: it arrives, but
    # the customer's device refuses it.
    _send(client, partner, did, body2, [chunks1[0], chunks2[1]])
    with pytest.raises(stream_v1.StreamFileError):
        _customer_reads(client, u, did, fid2)


def test_whole_and_chunked_files_in_one_delivery(client):
    u, partner, did, pub = _setup(client, "mixed@example.com", files=2)
    r = client.post(f"/api/v1/partner/deliveries/{did}/files", json=_file(), headers=partner)
    assert r.status_code == 201 and r.json()["status"] == "uploading"
    fid, chunks, body = _stream_body(did, pub, b"m" * (MB + 1))
    assert _send(client, partner, did, body, chunks)["status"] == "pending"
    files = client.get("/api/v1/inbox", headers=u["headers"]).json()[0]["files"]
    assert sorted(f["content_format"] for f in files) == ["stream-v1", "whole-v1"]


# ------------------------------------------------------------------ checks


def test_resume_retry_and_shape_checks(client):
    u, partner, did, pub = _setup(client, "resume@example.com")
    fid, chunks, body = _stream_body(did, pub, b"r" * (2 * MB + 1))
    assert client.post(_url(did), json=body, headers=partner).status_code == 201
    assert _put(client, partner, did, fid, 1, chunks[1]).status_code == 204
    # Sending the same chunk again is fine.
    assert _put(client, partner, did, fid, 1, chunks[1]).status_code == 204
    # Starting again after a lost answer returns the same upload.
    again = client.post(_url(did), json=body, headers=partner)
    assert again.status_code == 201 and again.json()["received"] == [1]
    assert client.get(_url(did, fid), headers=partner).json()["received"] == [1]
    # The same id with a different file is refused.
    assert client.post(_url(did), json={**body, "size_bytes": 5}, headers=partner
                       ).status_code == 409
    # Wrong length, unknown chunk, missing chunks.
    assert _put(client, partner, did, fid, 0, chunks[0][:-1]).status_code == 422
    assert _put(client, partner, did, fid, 9, chunks[0]).status_code == 422
    r = client.post(f"{_url(did, fid)}/complete", headers=partner)
    assert r.status_code == 409 and "0" in r.json()["detail"]


def test_sizes_and_types_are_checked(client, monkeypatch):
    u, partner, did, pub = _setup(client, "sizes@example.com")
    monkeypatch.setattr(get_settings(), "max_file_mb", 1)
    _, _, body = _stream_body(did, pub, b"s" * (MB + 1))
    assert client.post(_url(did), json=body, headers=partner).status_code == 413
    _, _, body = _stream_body(did, pub, b"s" * 10)
    assert client.post(_url(did), json={**body, "chunk_size": 4096}, headers=partner
                       ).status_code == 422
    assert client.post(_url(did), json={**body, "mime_type": "text/html"}, headers=partner
                       ).status_code == 415
    assert client.post(_url(did), json={**body, "stream_header": _b64(b"x" * 45)},
                       headers=partner).status_code == 422


def test_only_as_many_files_as_expected_even_unfinished(client):
    u, partner, did, pub = _setup(client, "count@example.com")
    _, _, body = _stream_body(did, pub, b"c" * 10)
    assert client.post(_url(did), json=body, headers=partner).status_code == 201
    _, _, other = _stream_body(did, pub, b"c" * 10)
    assert client.post(_url(did), json=other, headers=partner).status_code == 409
    assert client.post(f"/api/v1/partner/deliveries/{did}/files", json=_file(),
                       headers=partner).status_code == 409


def test_others_cannot_touch_the_upload_or_read_the_chunks(client):
    u, partner, did, pub = _setup(client, "mine@example.com")
    fid, chunks, body = _stream_body(did, pub, b"o" * 100)
    assert client.post(_url(did), json=body, headers=partner).status_code == 201
    other = _partner(client, name="Other & Co.")
    assert client.get(_url(did, fid), headers=other).status_code == 404
    assert _put(client, other, did, fid, 0, chunks[0]).status_code == 404
    assert client.post(f"{_url(did, fid)}/complete", headers=other).status_code == 404
    assert client.delete(_url(did, fid), headers=other).status_code == 404
    _put(client, partner, did, fid, 0, chunks[0])
    client.post(f"{_url(did, fid)}/complete", headers=partner)
    peek = make_user(client, "peek2@example.com")
    assert client.get(f"/api/v1/inbox/{did}/files/{fid}/chunks/0", headers=peek["headers"]
                      ).status_code == 404


# ------------------------------------------------------------------ limits


def test_inbox_limit_counts_every_firm_and_frees_on_reject(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "delivery_inbox_mb", 3)
    u, partner, did, pub = _setup(client, "inbox@example.com")
    fid, chunks, body = _stream_body(did, pub, b"i" * (2 * MB))
    _send(client, partner, did, body, chunks)
    # A second firm's file would take the inbox over 3 MB.
    second = _partner(client, name="Second & Co.")
    _accepts_stream(client, second)
    tid = _tijori_id(client, u)
    did2 = _deliver(client, second, tid, files=1).json()["id"]
    _, _, big = _stream_body(did2, pub, b"j" * (2 * MB))
    r = client.post(_url(did2), json=big, headers=second)
    assert r.status_code == 409 and r.json()["detail"] == "inbox_full"
    # Rejecting the first delivery frees the space.
    assert client.post(f"/api/v1/inbox/{did}/reject", headers=u["headers"]).status_code == 204
    assert client.post(_url(did2), json=big, headers=second).status_code == 201


def test_daily_limit_counts_whole_files_and_comes_back_on_cancel(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "partner_daily_mb", 3)
    u, partner, did, pub = _setup(client, "daily@example.com", files=3)
    r = client.post(f"/api/v1/partner/deliveries/{did}/files", json=_file(size=MB),
                    headers=partner)
    assert r.status_code == 201
    fid, _, body = _stream_body(did, pub, b"d" * MB)
    assert client.post(_url(did), json=body, headers=partner).status_code == 201
    _, _, over = _stream_body(did, pub, b"d" * (MB + 1))
    r = client.post(_url(did), json=over, headers=partner)
    assert r.status_code == 429 and r.json()["detail"] == "daily_limit"
    assert 0 < int(r.headers["retry-after"]) <= 86400
    # Cancelling the unfinished upload gives its bytes back.
    assert client.delete(_url(did, fid), headers=partner).status_code == 204
    assert client.post(_url(did), json=over, headers=partner).status_code == 201
    row = _db(client).scalars(select(PartnerUploadDay)).one()
    assert row.bytes_started == MB + MB + 1


def test_a_finished_file_cannot_be_cancelled_and_reject_keeps_the_day(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "partner_daily_mb", 2)
    u, partner, did, pub = _setup(client, "keep@example.com")
    fid, chunks, body = _stream_body(did, pub, b"k" * (MB + 1))
    _send(client, partner, did, body, chunks)
    assert client.delete(_url(did, fid), headers=partner).status_code == 409
    client.post(f"/api/v1/inbox/{did}/reject", headers=u["headers"])
    assert _db(client).scalars(select(PartnerUploadDay)).one().bytes_started == MB + 1


# ------------------------------------------------------------------ removal


def _queued(client) -> set[str]:
    return set(_db(client).scalars(select(StoredFileDeletion.storage_key)))


def _key(client, fid) -> str:
    return _db(client).get(DeliveryAttachment, fid).storage_key


def test_an_unfinished_upload_expires_with_its_chunks(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "partner_daily_mb", 2)
    u, partner, did, pub = _setup(client, "stale@example.com")
    fid, chunks, body = _stream_body(did, pub, b"e" * (MB + 1))
    client.post(_url(did), json=body, headers=partner)
    _put(client, partner, did, fid, 0, chunks[0])
    key = _key(client, fid)
    db = _db(client)
    a = db.get(DeliveryAttachment, fid)
    a.created_at = datetime.now(timezone.utc) - timedelta(hours=25)
    # It was counted on the day it started.
    db.scalars(select(PartnerUploadDay)).one().day = a.created_at.strftime("%Y-%m-%d")
    db.commit()
    assert client.get(_url(did, fid), headers=partner).status_code == 410
    result = partner_inbox.run_upkeep(_db(client))
    assert result["delivery_uploads_dropped"] == 1
    assert _db(client).get(DeliveryAttachment, fid) is None
    assert key in _queued(client)
    # Its bytes went back (to the day it was counted on), and the delivery
    # is still open for the file to be sent again.
    assert _db(client).get(PartnerDelivery, did).status == "uploading"
    _, _, again = _stream_body(did, pub, b"e" * (MB + 1))
    assert client.post(_url(did), json=again, headers=partner).status_code == 201


def test_accept_reject_and_expiry_remove_the_chunks(client):
    for action in ("accept", "reject", "expire"):
        u, partner, did, pub = _setup(client, f"{action}@example.com")
        fid, chunks, body = _stream_body(did, pub, b"a" * (MB + 1))
        _send(client, partner, did, body, chunks)
        key = _key(client, fid)
        if action == "accept":
            fam = _family(client, u)
            rec = _own_record(client, u, fam, "tax")
            r = client.post(f"/api/v1/inbox/{did}/accept",
                            json={"family_id": fam, "record_id": rec}, headers=u["headers"])
            assert r.status_code == 201, r.text
        elif action == "reject":
            client.post(f"/api/v1/inbox/{did}/reject", headers=u["headers"])
        else:
            db = _db(client)
            db.get(PartnerDelivery, did).expires_at = datetime.now(timezone.utc) - timedelta(1)
            db.commit()
            partner_inbox.run_upkeep(_db(client))
        assert key in _queued(client), action
        assert _db(client).get(DeliveryAttachment, fid) is None
    stream_files.remove_queued(_db(client))
    assert _db(client).scalars(select(StoredChunk)).all() == []


def test_account_deletion_and_firm_revocation_remove_the_chunks(client):
    u, partner, did, pub = _setup(client, "gone@example.com")
    fid, chunks, body = _stream_body(did, pub, b"g" * (MB + 1))
    _send(client, partner, did, body, chunks)
    key = _key(client, fid)
    r = client.post("/api/v1/me/delete-account",
                    json={"password": "password123", "confirm": "DELETE"}, headers=u["headers"])
    assert r.status_code == 200, r.text
    assert key in _queued(client)

    u2, partner2, did2, pub2 = _setup(client, "revoked@example.com")
    fid2, chunks2, body2 = _stream_body(did2, pub2, b"h" * (MB + 1))
    _send(client, partner2, did2, body2, chunks2)
    key2 = _key(client, fid2)
    db = _db(client)
    firm_id = db.get(PartnerDelivery, did2).partner_id
    partner_shares.end_for_partner(db, firm_id)
    db.commit()
    assert key2 in _queued(client)
    assert _db(client).get(PartnerDelivery, did2).status == "withdrawn"


def test_upkeep_keeps_the_chunks_of_waiting_deliveries(client):
    u, partner, did, pub = _setup(client, "keepchunks@example.com")
    fid, chunks, body = _stream_body(did, pub, b"w" * (MB + 1))
    _send(client, partner, did, body, chunks)
    result = stream_files.run_upkeep(_db(client))
    assert result["orphans"] == 0
    assert len(_db(client).scalars(select(StoredChunk)).all()) == 2
    assert _customer_reads(client, u, did, fid) == b"w" * (MB + 1)


def test_the_partner_tool_sends_a_large_file_in_chunks(client, monkeypatch, tmp_path):
    """tools/partner_send.py send, the sample code partners get: a file over
    the whole-file limit goes in chunks and the customer opens it."""
    import partner_send
    from starlette.testclient import TestClient

    u = _real_user(client, "tool.send@example.com")
    partner = _partner(client)
    _accepts_stream(client, partner)
    tid = _tijori_id(client, u)
    data = bytes((i * 11) & 0xFF for i in range(2 * MB + 7))
    path = tmp_path / "flat-handover.pdf"
    path.write_bytes(data)
    small = tmp_path / "receipt.pdf"
    small.write_bytes(b"%PDF small")
    monkeypatch.setattr(partner_send, "WHOLE_FILE_LIMIT", MB)
    monkeypatch.setattr(partner_send, "_client", lambda base: TestClient(
        client.app, base_url="http://testserver/api/v1", headers=partner))
    assert partner_send.send("http://testserver", tid, "0019", "0019-00001", "Flat papers",
                             ["Flat=B-1204"], [str(path), str(small)]) == 0
    item = client.get("/api/v1/inbox", headers=u["headers"]).json()[0]
    big = next(f for f in item["files"] if f["content_format"] == "stream-v1")
    assert _customer_reads(client, u, item["id"], big["id"]) == data
    assert any(f["content_format"] == "whole-v1" for f in item["files"])
