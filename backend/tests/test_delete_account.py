"""Delete account: everything the user created goes; others' data stays."""
from __future__ import annotations

import base64

import pytest
from sqlalchemy import func, select, text

from app.core.db import get_db
from app.core.ratelimit import limiter
from app.crypto import envelope
from app.models import (
    Activity,
    Family,
    FamilyContact,
    FlowRun,
    Record,
    RecordAttachment,
    RecordField,
    ShareGrant,
    User,
    UserKey,
    WrappedDEK,
)
from tests.conftest import make_user

SEALED = {"ciphertext": "c2VhbGVk", "nonce": "bm9uY2U=", "wrapped_dek": "a2V5"}


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _db(client):
    db = next(client.app.dependency_overrides[get_db]())
    # Enforce foreign keys like PostgreSQL does, so leftovers fail loudly.
    db.execute(text("PRAGMA foreign_keys=ON"))
    assert db.execute(text("PRAGMA foreign_keys")).scalar() == 1
    return db


def _count(db, model, *where):
    return db.scalar(select(func.count()).select_from(model).where(*where))


def _family_with_record(client, u, title):
    fam = client.post(
        "/api/v1/families", json={"name_meta": title}, headers=u["headers"]
    ).json()["id"]
    field = u["device"].encrypt_field("Insurer", f"{title} insurer")
    rec = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "insurance", "title_meta": title, "fields": [field]},
        headers=u["headers"],
    ).json()["id"]
    return fam, rec


def _share(client, owner, fam, rec, recipient_email):
    client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": recipient_email, "relation": "family"},
        headers=owner["headers"],
    )
    found = client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": recipient_email},
        headers=owner["headers"],
    ).json()
    got = client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()["fields"][0]
    dek = envelope.unwrap_dek(
        owner["device"].private, owner["device"].public, base64.b64decode(got["wrapped_dek"])
    )
    wrapped = base64.b64encode(
        envelope.wrap_dek(base64.b64decode(found["public_key"]), dek)
    ).decode()
    r = client.post(
        "/api/v1/shares",
        json={"record_id": rec, "recipient_email": recipient_email, "field_scope": ["Insurer"],
              "recipient_wrapped_deks": {"Insurer": wrapped}},
        headers=owner["headers"],
    )
    assert r.status_code == 201, r.text


def _delete(client, u, password="password123", confirm="DELETE"):
    return client.post(
        "/api/v1/me/delete-account", json={"password": password, "confirm": confirm},
        headers=u["headers"],
    )


def test_deletes_everything_the_user_created_and_nothing_else(client):
    leaver = make_user(client, "leaver@example.com")
    friend = make_user(client, "friend@example.com")
    fam, rec = _family_with_record(client, leaver, "Leaver home")
    friend_fam, friend_rec = _family_with_record(client, friend, "Friend home")

    # Lots of things hanging off the leaver's record.
    client.post(
        f"/api/v1/records/{rec}/activities",
        json={"kind": "Task", "content": SEALED}, headers=leaver["headers"],
    )
    client.post(
        "/api/v1/flows", json={"record_id": rec, "variant": "renew"}, headers=leaver["headers"]
    )
    content = b"%PDF policy"
    sealed = {"ciphertext": base64.b64encode(content + b"x" * 16).decode(),
              "nonce": "bm9uY2U=", "wrapped_dek": "a2V5"}
    client.post(
        f"/api/v1/records/{rec}/attachments",
        json={"kind": "document", "mime_type": "application/pdf", "size_bytes": len(content),
              "name": SEALED, "content": sealed},
        headers=leaver["headers"],
    )
    # Shares in both directions.
    _share(client, leaver, fam, rec, "friend@example.com")
    _share(client, friend, friend_fam, friend_rec, "leaver@example.com")

    db = _db(client)
    leaver_id = leaver["id"]
    r = _delete(client, leaver)
    assert r.status_code == 200, r.text
    assert r.json() == {"deleted": True, "records_deleted": 1, "families_deleted": 1}

    db = _db(client)
    assert db.get(User, leaver_id) is None
    assert _count(db, Record, Record.owner_user_id == leaver_id) == 0
    assert db.get(Family, fam) is None
    assert _count(db, FamilyContact, FamilyContact.family_id == fam) == 0
    assert _count(db, Activity, Activity.record_id == rec) == 0
    assert _count(db, FlowRun, FlowRun.record_id == rec) == 0
    assert _count(db, RecordAttachment, RecordAttachment.record_id == rec) == 0
    assert _count(db, RecordField, RecordField.record_id == rec) == 0
    assert _count(db, UserKey, UserKey.user_id == leaver_id) == 0
    assert _count(db, ShareGrant, ShareGrant.recipient_user_id == leaver_id) == 0

    # The friend's own data is untouched and still readable.
    assert db.get(Record, friend_rec) is not None
    seen = client.get(f"/api/v1/records/{friend_rec}", headers=friend["headers"]).json()
    assert friend["device"].decrypt_field(seen["fields"][0]) == "Friend home insurer"
    # Nothing shared from the deleted account remains visible to the friend.
    assert client.get("/api/v1/shares", headers=friend["headers"]).json() == []
    assert _count(db, WrappedDEK) >= 1

    # The session is dead and the audit chain is intact.
    assert client.get("/api/v1/auth/me", headers=leaver["headers"]).status_code == 401
    assert client.get("/api/v1/audit/verify", headers=friend["headers"]).json()["intact"] is True


def test_requires_password_and_confirmation(client):
    u = make_user(client, "careful@example.com")
    _family_with_record(client, u, "Home")
    assert _delete(client, u, password="wrong-password").status_code == 403
    assert _delete(client, u, confirm="delete").status_code == 422
    assert client.get("/api/v1/auth/me", headers=u["headers"]).status_code == 200


def test_shared_family_survives_when_others_remain(client):
    owner = make_user(client, "fam.owner@example.com")
    member = make_user(client, "fam.member@example.com")
    fam, owner_rec = _family_with_record(client, owner, "Owner home")
    client.post(
        f"/api/v1/families/{fam}/members",
        json={"user_email": "fam.member@example.com", "role": "member"},
        headers=owner["headers"],
    )
    member_rec = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "pets"},
        headers=member["headers"],
    ).json()["id"]

    assert _delete(client, member).json()["families_deleted"] == 0
    db = _db(client)
    assert db.get(Family, fam) is not None
    assert db.get(Record, owner_rec) is not None
    assert db.get(Record, member_rec) is None
