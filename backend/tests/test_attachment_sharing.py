"""Sharing attached files with a record (ADR-013)."""
from __future__ import annotations

import base64

import pytest
from sqlalchemy import select

from app.core.db import get_db
from app.core.ratelimit import limiter
from app.crypto import envelope
from app.models import AttachmentWrap, ShareGrant
from tests.conftest import make_user
from tests.test_attachments import _attachment
from tests.test_sharing_by_email import _rewrap, _setup


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


ASHA = "asha.kulkarni@example.com"


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _upload(client, owner, rec, content: bytes, name: str) -> str:
    r = client.post(
        f"/api/v1/records/{rec}/attachments",
        json=_attachment(owner["device"], content, name=name, mime="application/pdf"),
        headers=owner["headers"],
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def _owner_files(client, owner, rec) -> dict[str, dict]:
    listed = client.get(f"/api/v1/records/{rec}/attachments", headers=owner["headers"]).json()
    out = {}
    for a in listed:
        content = client.get(
            f"/api/v1/attachments/{a['id']}/content", headers=owner["headers"]
        ).json()["content"]
        out[a["id"]] = {"name": a["name"]["wrapped_dek"], "content": content["wrapped_dek"]}
    return out


def _rewrap_one(owner, wrapped_b64: str, recipient_public: bytes) -> str:
    dek = envelope.unwrap_dek(
        owner["device"].private, owner["device"].public, base64.b64decode(wrapped_b64)
    )
    return base64.b64encode(envelope.wrap_dek(recipient_public, dek)).decode()


def _file_wraps(client, owner, rec, recipient_public, file_ids):
    files = _owner_files(client, owner, rec)
    return {
        f: {
            "name_wrapped_dek": _rewrap_one(owner, files[f]["name"], recipient_public),
            "content_wrapped_dek": _rewrap_one(owner, files[f]["content"], recipient_public),
        }
        for f in file_ids
    }


def _recipient_public(client, owner, rec, email=ASHA) -> bytes:
    found = client.post(
        f"/api/v1/records/{rec}/share-recipient", json={"email": email},
        headers=owner["headers"],
    )
    assert found.status_code == 200, found.text
    return base64.b64decode(found.json()["public_key"])


def _share(client, owner, rec, file_ids, keys=("Insurer",), **extra):
    public = _recipient_public(client, owner, rec)
    return client.post(
        "/api/v1/shares",
        json={
            "record_id": rec,
            "recipient_email": ASHA,
            "field_scope": list(keys),
            "recipient_wrapped_deks": _rewrap(client, owner, rec, public, list(keys)),
            "attachment_scope": list(file_ids),
            "recipient_attachment_wraps": _file_wraps(client, owner, rec, public, file_ids),
            **extra,
        },
        headers=owner["headers"],
    )


def _open(client, user, att_id) -> bytes:
    sealed = client.get(f"/api/v1/attachments/{att_id}/content", headers=user["headers"])
    assert sealed.status_code == 200, sealed.text
    s = sealed.json()["content"]
    dek = envelope.unwrap_dek(
        user["device"].private, user["device"].public, base64.b64decode(s["wrapped_dek"])
    )
    return envelope.aes_like_decrypt(
        dek, base64.b64decode(s["nonce"]), base64.b64decode(s["ciphertext"])
    )


def test_recipient_sees_and_opens_only_shared_files(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed of Pune flat", "deed.pdf")
    private = _upload(client, owner, rec, b"%PDF private note", "private.pdf")

    r = _share(client, owner, rec, [deed])
    assert r.status_code == 201, r.text
    assert r.json()["attachment_scope"] == [deed]
    assert r.json()["recipient_public_key"]

    listed = client.get(f"/api/v1/records/{rec}/attachments", headers=friend["headers"])
    assert listed.status_code == 200
    assert [a["id"] for a in listed.json()] == [deed]
    assert friend["device"].decrypt_field(listed.json()[0]["name"]) == "deed.pdf"
    assert _open(client, friend, deed) == b"%PDF deed of Pune flat"

    # Not shared: invisible, and can't be fetched directly.
    assert client.get(
        f"/api/v1/attachments/{private}/content", headers=friend["headers"]
    ).status_code == 404
    # The owner still sees both, with their own keys.
    assert len(_owner_files(client, owner, rec)) == 2


def test_recipient_cannot_add_or_delete_files(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    assert _share(client, owner, rec, [deed]).status_code == 201

    up = client.post(
        f"/api/v1/records/{rec}/attachments",
        json=_attachment(friend["device"], b"%PDF mine", mime="application/pdf"),
        headers=friend["headers"],
    )
    assert up.status_code == 404
    assert client.delete(f"/api/v1/attachments/{deed}", headers=friend["headers"]).status_code == 404
    assert client.post(
        f"/api/v1/attachments/{deed}/share-wraps", json={"wraps": []}, headers=friend["headers"]
    ).status_code == 404


def test_details_only_share_shows_no_files(client):
    owner, friend, rec = _setup(client)
    _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    assert _share(client, owner, rec, []).status_code == 201
    listed = client.get(f"/api/v1/records/{rec}/attachments", headers=friend["headers"])
    assert listed.status_code == 200 and listed.json() == []


def test_unticking_a_file_and_stopping_the_share_remove_access(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    bill = _upload(client, owner, rec, b"%PDF bill", "bill.pdf")
    grant = _share(client, owner, rec, [deed, bill]).json()["id"]

    # Untick the bill.
    assert _share(client, owner, rec, [deed]).status_code == 201
    ids = [a["id"] for a in client.get(
        f"/api/v1/records/{rec}/attachments", headers=friend["headers"]
    ).json()]
    assert ids == [deed]
    assert client.get(
        f"/api/v1/attachments/{bill}/content", headers=friend["headers"]
    ).status_code == 404

    # Stop sharing: no files, and their wrapped keys are gone.
    assert client.delete(f"/api/v1/shares/{grant}", headers=owner["headers"]).status_code == 200
    assert client.get(
        f"/api/v1/attachments/{deed}/content", headers=friend["headers"]
    ).status_code == 404
    assert _db(client).scalars(select(AttachmentWrap)).all() == []


def test_expired_share_stops_file_access(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    grant_id = _share(client, owner, rec, [deed]).json()["id"]
    db = _db(client)
    db.get(ShareGrant, grant_id).expires_at = "2000-01-01"
    db.commit()
    assert client.get(
        f"/api/v1/attachments/{deed}/content", headers=friend["headers"]
    ).status_code == 404


def test_new_file_is_shared_with_existing_recipients(client):
    owner, friend, rec = _setup(client)
    grant = _share(client, owner, rec, []).json()
    new = _upload(client, owner, rec, b"%PDF new policy", "policy.pdf")

    shares = client.get(f"/api/v1/records/{rec}/shares", headers=owner["headers"]).json()
    public = base64.b64decode(shares[0]["recipient_public_key"])
    wraps = _file_wraps(client, owner, rec, public, [new])[new]
    r = client.post(
        f"/api/v1/attachments/{new}/share-wraps",
        json={"wraps": [{"grant_id": grant["id"], **wraps}]},
        headers=owner["headers"],
    )
    assert r.status_code == 204, r.text
    assert _open(client, friend, new) == b"%PDF new policy"
    assert client.get(
        f"/api/v1/records/{rec}/shares", headers=owner["headers"]
    ).json()[0]["attachment_scope"] == [new]


def test_wraps_for_another_records_share_are_refused(client):
    owner, friend, rec = _setup(client)
    grant = _share(client, owner, rec, []).json()
    other = client.post(
        "/api/v1/records",
        json={"family_id": client.get("/api/v1/records/" + rec, headers=owner["headers"])
              .json()["family_id"], "category": "property"},
        headers=owner["headers"],
    ).json()["id"]
    att = _upload(client, owner, other, b"%PDF other", "other.pdf")
    r = client.post(
        f"/api/v1/attachments/{att}/share-wraps",
        json={"wraps": [{"grant_id": grant["id"], "name_wrapped_dek": "AA==",
                         "content_wrapped_dek": "AA=="}]},
        headers=owner["headers"],
    )
    assert r.status_code == 422


def test_file_outside_the_record_or_missing_key_is_refused(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    public = _recipient_public(client, owner, rec)
    base = {
        "record_id": rec, "recipient_email": ASHA, "field_scope": ["Insurer"],
        "recipient_wrapped_deks": _rewrap(client, owner, rec, public, ["Insurer"]),
    }
    missing = client.post(
        "/api/v1/shares", json={**base, "attachment_scope": [deed]}, headers=owner["headers"]
    )
    assert missing.status_code == 422
    stranger = client.post(
        "/api/v1/shares", json={**base, "attachment_scope": ["not-a-file"]},
        headers=owner["headers"],
    )
    assert stranger.status_code == 422


def test_deleting_the_file_or_the_recipient_account_removes_wraps(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    bill = _upload(client, owner, rec, b"%PDF bill", "bill.pdf")
    _share(client, owner, rec, [deed, bill])
    db = _db(client)
    assert len(db.scalars(select(AttachmentWrap)).all()) == 2

    assert client.delete(f"/api/v1/attachments/{bill}", headers=owner["headers"]).status_code == 204
    db.expire_all()
    assert [w.attachment_id for w in db.scalars(select(AttachmentWrap)).all()] == [deed]
    assert client.get(
        f"/api/v1/records/{rec}/shares", headers=owner["headers"]
    ).json()[0]["attachment_scope"] == [deed]

    r = client.post(
        "/api/v1/me/delete-account",
        json={"password": "password123", "confirm": "DELETE"},
        headers=friend["headers"],
    )
    assert r.status_code == 200, r.text
    db.expire_all()
    assert db.scalars(select(AttachmentWrap)).all() == []


def test_deleting_the_owner_account_removes_wraps(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    _share(client, owner, rec, [deed])
    r = client.post(
        "/api/v1/me/delete-account",
        json={"password": "password123", "confirm": "DELETE"},
        headers=owner["headers"],
    )
    assert r.status_code == 200, r.text
    assert _db(client).scalars(select(AttachmentWrap)).all() == []


def test_outsider_still_gets_nothing(client):
    owner, friend, rec = _setup(client)
    outsider = make_user(client, "outsider.files@example.com")
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    _share(client, owner, rec, [deed])
    assert client.get(
        f"/api/v1/records/{rec}/attachments", headers=outsider["headers"]
    ).status_code == 404
    assert client.get(
        f"/api/v1/attachments/{deed}/content", headers=outsider["headers"]
    ).status_code == 404


def test_updating_details_without_a_file_list_keeps_files(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    assert _share(client, owner, rec, [deed]).status_code == 201

    # Change only the details (no attachment_scope sent): the file stays.
    public = _recipient_public(client, owner, rec)
    keys = ["Insurer", "Nominee"]
    r = client.post(
        "/api/v1/shares",
        json={"record_id": rec, "recipient_email": ASHA, "field_scope": keys,
              "recipient_wrapped_deks": _rewrap(client, owner, rec, public, keys)},
        headers=owner["headers"],
    )
    assert r.status_code == 201, r.text
    assert r.json()["attachment_scope"] == [deed]
    assert _open(client, friend, deed) == b"%PDF deed"


def test_listing_gives_each_caller_their_own_content_key(client):
    owner, friend, rec = _setup(client)
    deed = _upload(client, owner, rec, b"%PDF deed", "deed.pdf")
    _share(client, owner, rec, [deed])
    mine = client.get(f"/api/v1/records/{rec}/attachments", headers=owner["headers"]).json()[0]
    theirs = client.get(f"/api/v1/records/{rec}/attachments", headers=friend["headers"]).json()[0]
    assert mine["content_wrapped_dek"] and theirs["content_wrapped_dek"]
    assert mine["content_wrapped_dek"] != theirs["content_wrapped_dek"]
    content = client.get(f"/api/v1/attachments/{deed}/content", headers=friend["headers"]).json()
    assert content["content"]["wrapped_dek"] == theirs["content_wrapped_dek"]
