"""Files uploaded in chunks (ADR-023): switch, category, limits, access,
resume, finishing, deletion and the daily upkeep."""
from __future__ import annotations

import base64
import os
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from sqlalchemy import select

from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.crypto import envelope
from app.models import (
    RecordAttachment,
    StoredChunk,
    StoredFileDeletion,
    UploadSession,
    UploadSessionChunk,
)
from app.services import stream_files
from tests.conftest import make_user
from tests.test_attachments import _seal

sys.path.insert(0, str(Path(__file__).parents[1] / "tools"))
import stream_v1  # noqa: E402

MB = 1 << 20


@pytest.fixture(autouse=True)
def _on(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "stream_files", "on")
    monkeypatch.setattr(s, "stream_file_categories", "bank")
    monkeypatch.setattr(s, "file_store", "db")
    limiter.reset()
    yield
    limiter.reset()


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _family(client, u):
    return client.post("/api/v1/families", json={"name_meta": "Dhonde"},
                       headers=u["headers"]).json()["id"]


def _record(client, u, fam, category="bank"):
    r = client.post("/api/v1/records", json={"family_id": fam, "category": category},
                    headers=u["headers"])
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _sealed_file(u, rec, data: bytes):
    """What the app does: a fresh DEK, the file sealed in chunks to its place,
    the DEK wrapped to the owner."""
    att = os.urandom(16).hex()
    dek = envelope.generate_dek()
    header, chunks = stream_v1.seal_stream(dek, f"rec:{rec}|att:{att}|content", data)
    body = {
        "id": att,
        "kind": "document",
        "mime_type": "application/pdf",
        "size_bytes": len(data),
        "name": _seal(u["device"], b"statement-march.pdf"),
        "content_wrapped_dek": base64.b64encode(envelope.wrap_dek(u["device"].public, dek)).decode(),
        "stream_header": base64.b64encode(header).decode(),
        "chunk_size": MB,
    }
    return att, dek, header, chunks, body


def _start(client, u, rec, body):
    return client.post(f"/api/v1/records/{rec}/attachments/uploads", json=body,
                       headers=u["headers"])


def _put(client, u, upload, n, data):
    return client.put(f"/api/v1/attachments/uploads/{upload}/chunks/{n}", content=data,
                      headers={**u["headers"], "Content-Type": "application/octet-stream"})


def _upload_all(client, u, rec, data: bytes):
    att, dek, header, chunks, body = _sealed_file(u, rec, data)
    r = _start(client, u, rec, body)
    assert r.status_code == 201, r.text
    upload = r.json()["upload_id"]
    for i, c in enumerate(chunks):
        assert _put(client, u, upload, i, c).status_code == 204
    done = client.post(f"/api/v1/attachments/uploads/{upload}/complete", headers=u["headers"])
    assert done.status_code == 201, done.text
    return att, dek


def _download(client, u, att) -> bytes:
    meta = client.get(f"/api/v1/attachments/{att}/content", headers=u["headers"])
    assert meta.status_code == 200, meta.text
    m = meta.json()
    assert m["content_format"] == "stream-v1" and m["content"] is None
    dek = envelope.unwrap_dek(u["device"].private, u["device"].public,
                              base64.b64decode(m["content_wrapped_dek"]))
    chunks = []
    for i in range(m["chunk_count"]):
        r = client.get(f"/api/v1/attachments/{att}/chunks/{i}", headers=u["headers"])
        assert r.status_code == 200
        chunks.append(r.content)
    rec = m.get("record_id") or _db(client).get(RecordAttachment, att).record_id
    return stream_v1.open_stream(dek, f"rec:{rec}|att:{att}|content",
                                 base64.b64decode(m["stream_header"]), chunks)


def test_upload_and_download_in_chunks(client):
    u = make_user(client, "stream@example.com")
    rec = _record(client, u, _family(client, u))
    data = os.urandom(2 * MB + 777)
    att, _ = _upload_all(client, u, rec, data)

    listed = client.get(f"/api/v1/records/{rec}/attachments", headers=u["headers"]).json()
    assert listed[0]["id"] == att
    assert listed[0]["content_format"] == "stream-v1"
    assert listed[0]["chunk_count"] == 3 and listed[0]["chunk_size"] == MB
    assert _download(client, u, att) == data

    row = _db(client).get(RecordAttachment, att)
    assert row.content_ciphertext == b"" and row.storage_key.startswith("files/")
    assert att not in row.storage_key  # random, not the file id
    # Nothing readable is stored.
    stored = _db(client).scalars(select(StoredChunk)).all()
    assert len(stored) == 3 and all(data[:64] not in c.data for c in stored)


def test_empty_file(client):
    u = make_user(client, "empty@example.com")
    rec = _record(client, u, _family(client, u))
    att, _ = _upload_all(client, u, rec, b"")
    assert _download(client, u, att) == b""


def test_switch_off_refuses_new_uploads_but_old_files_open(client, monkeypatch):
    u = make_user(client, "off@example.com")
    rec = _record(client, u, _family(client, u))
    att, _ = _upload_all(client, u, rec, b"%PDF statement")
    monkeypatch.setattr(get_settings(), "stream_files", "off")
    _, _, _, _, body = _sealed_file(u, rec, b"more")
    assert _start(client, u, rec, body).status_code == 404
    assert _download(client, u, att) == b"%PDF statement"


def test_only_allowed_categories(client):
    u = make_user(client, "cat@example.com")
    rec = _record(client, u, _family(client, u), category="property")
    _, _, _, _, body = _sealed_file(u, rec, b"deed")
    assert _start(client, u, rec, body).status_code == 409


def test_all_categories(client, monkeypatch):
    monkeypatch.setattr(get_settings(), "stream_file_categories", "all")
    u = make_user(client, "allcats@example.com")
    fam = _family(client, u)
    for category in ("property", "health", "recipes"):
        rec = _record(client, u, fam, category=category)
        _, _, _, _, body = _sealed_file(u, rec, b"deed")
        assert _start(client, u, rec, body).status_code == 201, category


def test_limits_and_checks_at_start(client, monkeypatch):
    u = make_user(client, "limits@example.com")
    rec = _record(client, u, _family(client, u))
    _, _, _, _, body = _sealed_file(u, rec, b"x")
    assert _start(client, u, rec, {**body, "size_bytes": 200 * MB + 1}).status_code == 413
    assert _start(client, u, rec, {**body, "chunk_size": 65536}).status_code == 422
    bad = base64.b64encode(b"XXXX" + base64.b64decode(body["stream_header"])[4:]).decode()
    assert _start(client, u, rec, {**body, "stream_header": bad}).status_code == 422
    assert _start(client, u, rec, {**body, "mime_type": "application/x-msdownload"}).status_code == 415
    monkeypatch.setattr(get_settings(), "max_file_mb", 1)
    assert _start(client, u, rec, {**body, "size_bytes": MB + 1}).status_code == 413


def test_wrong_chunk_lengths_and_numbers_refused(client):
    u = make_user(client, "len@example.com")
    rec = _record(client, u, _family(client, u))
    _, _, _, chunks, body = _sealed_file(u, rec, os.urandom(MB + 10))
    upload = _start(client, u, rec, body).json()["upload_id"]
    assert _put(client, u, upload, 0, chunks[0][:-1]).status_code == 422
    assert _put(client, u, upload, 1, chunks[0]).status_code == 422  # last is short
    assert _put(client, u, upload, 2, chunks[1]).status_code == 422  # no chunk 2
    assert _put(client, u, upload, 0, chunks[0] + b"xx").status_code == 413


def test_finish_needs_every_chunk_and_resume_works(client):
    u = make_user(client, "resume@example.com")
    rec = _record(client, u, _family(client, u))
    data = os.urandom(2 * MB + 1)
    att, _, _, chunks, body = _sealed_file(u, rec, data)
    upload = _start(client, u, rec, body).json()["upload_id"]
    assert _put(client, u, upload, 0, chunks[0]).status_code == 204
    assert _put(client, u, upload, 2, chunks[2]).status_code == 204
    r = client.post(f"/api/v1/attachments/uploads/{upload}/complete", headers=u["headers"])
    assert r.status_code == 409 and "[1]" in r.json()["detail"]
    # The app comes back: the same start gives the same upload, with progress.
    again = _start(client, u, rec, body).json()
    assert again["upload_id"] == upload and again["received"] == [0, 2]
    assert client.get(f"/api/v1/attachments/uploads/{upload}",
                      headers=u["headers"]).json()["received"] == [0, 2]
    # Sending a chunk twice is harmless.
    assert _put(client, u, upload, 0, chunks[0]).status_code == 204
    assert _put(client, u, upload, 1, chunks[1]).status_code == 204
    assert client.post(f"/api/v1/attachments/uploads/{upload}/complete",
                       headers=u["headers"]).status_code == 201
    assert _download(client, u, att) == data
    db = _db(client)
    assert db.scalars(select(UploadSession)).all() == []
    assert db.scalars(select(UploadSessionChunk)).all() == []


def test_same_id_from_someone_else_is_refused(client):
    u = make_user(client, "first@example.com")
    rec = _record(client, u, _family(client, u))
    _, _, _, _, body = _sealed_file(u, rec, b"abc")
    assert _start(client, u, rec, body).status_code == 201
    assert _start(client, u, rec, {**body, "size_bytes": 4}).status_code == 409


def test_other_people_cannot_touch_an_upload_or_read_chunks(client):
    u = make_user(client, "owner.s@example.com")
    other = make_user(client, "other.s@example.com")
    rec = _record(client, u, _family(client, u))
    _, _, _, chunks, body = _sealed_file(u, rec, b"secret statement")
    upload = _start(client, u, rec, body).json()["upload_id"]
    assert _put(client, other, upload, 0, chunks[0]).status_code == 404
    assert client.get(f"/api/v1/attachments/uploads/{upload}",
                      headers=other["headers"]).status_code == 404
    assert client.post(f"/api/v1/attachments/uploads/{upload}/complete",
                       headers=other["headers"]).status_code == 404
    assert client.delete(f"/api/v1/attachments/uploads/{upload}",
                         headers=other["headers"]).status_code == 404
    # Someone else can't start an upload on this record either.
    _, _, _, _, body2 = _sealed_file(other, rec, b"x")
    assert _start(client, other, rec, body2).status_code == 404
    _put(client, u, upload, 0, chunks[0])
    client.post(f"/api/v1/attachments/uploads/{upload}/complete", headers=u["headers"])
    att = body["id"]
    assert client.get(f"/api/v1/attachments/{att}/chunks/0",
                      headers=other["headers"]).status_code == 404
    assert client.get(f"/api/v1/attachments/{att}/content",
                      headers=other["headers"]).status_code == 404


def test_plan_storage_counts_unfinished_uploads(client, monkeypatch):
    from app.services import plans

    u = make_user(client, "quota@example.com")
    rec = _record(client, u, _family(client, u))
    limit = 3 * MB

    def fake_limits(db, family_id):
        owner = db.get(__import__("app.models", fromlist=["User"]).User, u["id"])
        return owner, plans.PLANS["base"].__class__(**{**plans.PLANS["base"].__dict__,
                                                      "storage_bytes": limit})

    monkeypatch.setattr(plans, "family_limits", fake_limits)
    monkeypatch.setattr(plans, "record_is_writable", lambda db, rec, plan=None: True)
    _, _, _, _, b1 = _sealed_file(u, rec, os.urandom(2 * MB))
    assert _start(client, u, rec, b1).status_code == 201
    _, _, _, _, b2 = _sealed_file(u, rec, os.urandom(2 * MB))
    assert _start(client, u, rec, b2).status_code == 402


def test_cancel_removes_the_chunks(client):
    u = make_user(client, "cancel@example.com")
    rec = _record(client, u, _family(client, u))
    _, _, _, chunks, body = _sealed_file(u, rec, b"half")
    upload = _start(client, u, rec, body).json()["upload_id"]
    _put(client, u, upload, 0, chunks[0])
    assert client.delete(f"/api/v1/attachments/uploads/{upload}",
                         headers=u["headers"]).status_code == 204
    db = _db(client)
    assert db.scalars(select(StoredChunk)).all() == []
    assert db.scalars(select(StoredFileDeletion)).all() == []


def test_deleting_the_file_removes_its_chunks(client):
    u = make_user(client, "del@example.com")
    rec = _record(client, u, _family(client, u))
    att, _ = _upload_all(client, u, rec, os.urandom(MB + 5))
    assert client.delete(f"/api/v1/attachments/{att}", headers=u["headers"]).status_code == 204
    db = _db(client)
    assert db.scalars(select(StoredChunk)).all() == []
    assert db.scalars(select(StoredFileDeletion)).all() == []


def test_deleting_the_record_and_the_account_queue_the_chunks(client):
    u = make_user(client, "acct@example.com")
    fam = _family(client, u)
    rec = _record(client, u, fam)
    _upload_all(client, u, rec, b"statement one")
    rec2 = _record(client, u, fam)
    _, _, _, chunks, body = _sealed_file(u, rec2, b"half done")
    upload = _start(client, u, rec2, body).json()["upload_id"]
    _put(client, u, upload, 0, chunks[0])

    r = client.post("/api/v1/me/delete-account",
                    json={"password": "password123", "confirm": "DELETE"},
                    headers=u["headers"])
    assert r.status_code == 200, r.text
    db = _db(client)
    assert db.scalars(select(UploadSession)).all() == []
    assert len(db.scalars(select(StoredFileDeletion)).all()) == 2
    result = stream_files.run_upkeep(db)
    assert result["removed"] == 2
    assert db.scalars(select(StoredChunk)).all() == []


def test_upkeep_drops_expired_uploads_and_leftovers(client):
    u = make_user(client, "upkeep@example.com")
    rec = _record(client, u, _family(client, u))
    _, _, _, chunks, body = _sealed_file(u, rec, b"left behind")
    upload = _start(client, u, rec, body).json()["upload_id"]
    _put(client, u, upload, 0, chunks[0])
    keep, _ = _upload_all(client, u, rec, b"kept")
    db = _db(client)
    s = db.get(UploadSession, upload)
    s.expires_at = datetime.now(timezone.utc) - timedelta(minutes=1)
    db.add(StoredChunk(storage_key="files/leftover", chunk_index=0, data=b"x"))
    db.commit()
    assert _put(client, u, upload, 0, chunks[0]).status_code == 410

    result = stream_files.run_upkeep(db)
    assert result == {"expired": 1, "removed": 1, "orphans": 1}
    keys = {c.storage_key for c in db.scalars(select(StoredChunk)).all()}
    assert keys == {db.get(RecordAttachment, keep).storage_key}
    assert _download(client, u, keep) == b"kept"
