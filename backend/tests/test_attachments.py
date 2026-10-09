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
