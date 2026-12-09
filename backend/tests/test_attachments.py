"""Encrypted attachments + field upserts: ciphertext only, family-only, audited."""
from __future__ import annotations

import base64
import os

from sqlalchemy import select

from app.core.db import get_db
from app.crypto import envelope
from app.models import RecordAttachment
from tests.conftest import make_user


def _family(client, u):
    r = client.post("/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"])
    return r.json()["id"]


def _record(client, u, fam, category="property"):
    r = client.post(
        "/api/v1/records", json={"family_id": fam, "category": category}, headers=u["headers"]
    )
    return r.json()["id"]


def _seal(device, data: bytes) -> dict:
    dek = envelope.generate_dek()
    nonce, blob = envelope.aes_like_encrypt(dek, data)
    return {
        "ciphertext": base64.b64encode(blob).decode(),
        "nonce": base64.b64encode(nonce).decode(),
        "wrapped_dek": base64.b64encode(envelope.wrap_dek(device.public, dek)).decode(),
    }


def _attachment(device, content: bytes, name="maintenance-bill-oct.jpg", mime="image/jpeg"):
    return {
        "kind": "bill",
        "mime_type": mime,
        "size_bytes": len(content),
        "name": _seal(device, name.encode()),
        "content": _seal(device, content),
    }


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def test_upload_list_download_roundtrip(client):
    u = make_user(client, "att@example.com")
    rec = _record(client, u, _family(client, u))
    content = b"\xff\xd8 Society maintenance bill Flat 1203 " + os.urandom(64)

    r = client.post(
        f"/api/v1/records/{rec}/attachments",
        json=_attachment(u["device"], content),
        headers=u["headers"],
    )
    assert r.status_code == 201, r.text
    listed = client.get(f"/api/v1/records/{rec}/attachments", headers=u["headers"]).json()
    assert len(listed) == 1 and "content" not in listed[0]
    assert u["device"].decrypt_field(listed[0]["name"]) == "maintenance-bill-oct.jpg"

    body = client.get(
        f"/api/v1/attachments/{listed[0]['id']}/content", headers=u["headers"]
    ).json()
    sealed = body["content"]
    wrapped = base64.b64decode(sealed["wrapped_dek"])
    dek = envelope.unwrap_dek(u["device"].private, u["device"].public, wrapped)
    plain = envelope.aes_like_decrypt(
        dek, base64.b64decode(sealed["nonce"]), base64.b64decode(sealed["ciphertext"])
    )
    assert plain == content

    stored = _db(client).scalars(select(RecordAttachment)).one()
    assert b"Flat 1203" not in stored.content_ciphertext
    assert b"maintenance" not in stored.name_ciphertext


def test_office_csv_and_text_files_are_accepted(client):
    """ADR-020: the modern Office formats, CSV and text; the old ones aren't."""
    u = make_user(client, "office@example.com")
    rec = _record(client, u, _family(client, u))
    url = f"/api/v1/records/{rec}/attachments"
    for name, mime in [
        ("lease.docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
        ("budget.xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
        ("plan.pptx", "application/vnd.openxmlformats-officedocument.presentationml.presentation"),
        ("bank.csv", "text/csv"),
        ("notes.txt", "text/plain"),
    ]:
        body = _attachment(u["device"], b"PK\x03\x04 content", name=name, mime=mime)
        assert client.post(url, json=body, headers=u["headers"]).status_code == 201, name
    for mime in (
        "application/msword",
        "application/vnd.ms-excel",
        "application/vnd.ms-word.document.macroEnabled.12",
    ):
        body = _attachment(u["device"], b"old", name="old.doc", mime=mime)
        assert client.post(url, json=body, headers=u["headers"]).status_code == 415, mime


def test_rejects_wrong_type_bad_size_and_outsiders(client):
    owner = make_user(client, "owner2@example.com")
    outsider = make_user(client, "outsider2@example.com")
    rec = _record(client, owner, _family(client, owner))
    content = b"%PDF-1.7 fake"

    exe = _attachment(owner["device"], content, mime="application/x-msdownload")
    assert client.post(
        f"/api/v1/records/{rec}/attachments", json=exe, headers=owner["headers"]
    ).status_code == 415

    lying = _attachment(owner["device"], content, mime="application/pdf")
    lying["size_bytes"] = 1
    assert client.post(
        f"/api/v1/records/{rec}/attachments", json=lying, headers=owner["headers"]
    ).status_code == 422

    ok = _attachment(owner["device"], content, mime="application/pdf")
    att = client.post(
        f"/api/v1/records/{rec}/attachments", json=ok, headers=owner["headers"]
    ).json()["id"]
    assert client.get(
        f"/api/v1/records/{rec}/attachments", headers=outsider["headers"]
    ).status_code == 404
    assert client.get(
        f"/api/v1/attachments/{att}/content", headers=outsider["headers"]
    ).status_code == 404
    assert client.delete(
        f"/api/v1/attachments/{att}", headers=outsider["headers"]
    ).status_code == 404
    assert client.delete(f"/api/v1/attachments/{att}", headers=owner["headers"]).status_code == 204


def test_upsert_fields_replaces_value(client):
    u = make_user(client, "upsert@example.com")
    rec = _record(client, u, _family(client, u))
    d = u["device"]

    r = client.post(
        f"/api/v1/records/{rec}/fields",
        json={"fields": [d.encrypt_field("Address / location", "Old address")]},
        headers=u["headers"],
    )
    assert r.status_code == 200, r.text
    r = client.post(
        f"/api/v1/records/{rec}/fields",
        json={"fields": [d.encrypt_field("Address / location", "Flat 1203, Lodha Park")]},
        headers=u["headers"],
    )
    fields = r.json()["fields"]
    assert len(fields) == 1
    assert d.decrypt_field(fields[0]) == "Flat 1203, Lodha Park"

    assert client.get("/api/v1/audit/verify", headers=u["headers"]).json()["intact"] is True


def test_upsert_removes_cleared_fields_and_their_keys(client):
    from app.models import ObjectCrypto, RecordField, WrappedDEK

    u = make_user(client, "clear@example.com")
    rec = _record(client, u, _family(client, u))
    d = u["device"]
    client.post(
        f"/api/v1/records/{rec}/fields",
        json={
            "fields": [
                d.encrypt_field("Lender", "HDFC"),
                d.encrypt_field("Loan reference", "LN-1"),
            ]
        },
        headers=u["headers"],
    )
    db = _db(client)
    old = db.scalars(
        select(RecordField).where(RecordField.record_id == rec, RecordField.field_key == "Lender")
    ).one()
    old_crypto = old.crypto_id

    r = client.post(
        f"/api/v1/records/{rec}/fields",
        json={
            "fields": [d.encrypt_field("Loan reference", "LN-2")],
            "remove_field_keys": ["Lender"],
        },
        headers=u["headers"],
    )
    assert r.status_code == 200, r.text
    fields = r.json()["fields"]
    assert [f["field_key"] for f in fields] == ["Loan reference"]
    assert d.decrypt_field(fields[0]) == "LN-2"

    db = _db(client)
    assert db.get(ObjectCrypto, old_crypto) is None
    assert db.scalars(select(WrappedDEK).where(WrappedDEK.crypto_id == old_crypto)).all() == []

    # Removing alone works; an empty update is rejected.
    r = client.post(
        f"/api/v1/records/{rec}/fields",
        json={"remove_field_keys": ["Loan reference"]},
        headers=u["headers"],
    )
    assert r.status_code == 200 and r.json()["fields"] == []
    assert client.post(
        f"/api/v1/records/{rec}/fields", json={}, headers=u["headers"]
    ).status_code == 422


def test_rename_record_family_only(client):
    owner = make_user(client, "rename@example.com")
    outsider = make_user(client, "rename-out@example.com")
    rec = _record(client, owner, _family(client, owner))

    r = client.patch(
        f"/api/v1/records/{rec}",
        json={"title_meta": "  Pune flat ", "subtype_meta": "Residential"},
        headers=owner["headers"],
    )
    assert r.status_code == 200, r.text
    assert r.json()["title_meta"] == "Pune flat"
    assert r.json()["subtype_meta"] == "Residential"

    # Omitted values stay as they are.
    r = client.patch(
        f"/api/v1/records/{rec}", json={"title_meta": "Home"}, headers=owner["headers"]
    )
    assert r.json()["subtype_meta"] == "Residential"

    assert client.patch(
        f"/api/v1/records/{rec}", json={"title_meta": "x"}, headers=outsider["headers"]
    ).status_code in (403, 404)
    assert client.post(
        f"/api/v1/records/{rec}/fields",
        json={"remove_field_keys": ["Lender"]},
        headers=outsider["headers"],
    ).status_code in (403, 404)
    assert client.patch(
        f"/api/v1/records/{rec}", json={"title_meta": "x" * 121}, headers=owner["headers"]
    ).status_code == 422


def test_voice_note_is_stored_encrypted(client):
    u = make_user(client, "voice@example.com")
    rec = _record(client, u, _family(client, u), category="loans")
    audio = b"\x00\x00\x00\x1cftypM4A " + b"spoken loan details " + os.urandom(256)
    body = _attachment(u["device"], audio, name="Voice note 22 Oct.m4a", mime="audio/mp4")
    body["kind"] = "audio"
    r = client.post(f"/api/v1/records/{rec}/attachments", json=body, headers=u["headers"])
    assert r.status_code == 201, r.text
    assert r.json()["kind"] == "audio" and r.json()["mime_type"] == "audio/mp4"

    stored = _db(client).scalars(select(RecordAttachment)).one()
    assert b"spoken loan details" not in stored.content_ciphertext
    assert b"Voice note" not in stored.name_ciphertext

    # Other audio formats are still refused.
    other = _attachment(u["device"], audio, mime="audio/x-wav")
    other["kind"] = "audio"
    assert client.post(f"/api/v1/records/{rec}/attachments", json=other,
                       headers=u["headers"]).status_code == 415
