"""Delete account: everything the user created goes; others' data stays."""
from __future__ import annotations

import base64

import pytest
from sqlalchemy import func, select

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
    # PostgreSQL enforces foreign keys, so leftovers fail loudly.
    return next(client.app.dependency_overrides[get_db]())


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


# Every column that points at a user, and how deletion handles it. A new one
# must be added to app/services/account_deletion.py and here, or deleting
# accounts fails (PostgreSQL refuses while anything still points at them).
HANDLED_USER_COLUMNS = {
    ("account_crypto_profiles", "user_id"),
    ("account_plans", "user_id"),
    ("activities", "approved_by"),  # cleared on others' tasks
    ("activities", "assignee_user_id"),  # cleared on others' tasks
    ("checkin_answers", "user_id"),
    ("device_keys", "user_id"),
    ("device_lists", "user_id"),
    ("emergency_requests", "requester_user_id"),
    ("emergency_rules", "recipient_user_id"),
    ("family_contacts", "added_by"),  # credited to a remaining member
    ("family_members", "user_id"),
    ("link_sessions", "user_id"),
    ("notification_preferences", "user_id"),
    ("partner_connections", "user_id"),
    # ADR-017 slice 3 (partner_shares.on_account_deleted).
    ("partner_access_log", "user_id"),
    ("partner_requests", "user_id"),
    ("partner_shares", "user_id"),
    ("partner_deliveries", "recipient_user_id"),
    ("partner_reports", "user_id"),
    ("rights_requests", "user_id"),  # kept 3 years without the account id
    ("support_threads", "user_id"),  # grievances kept 3 years, others deleted
    ("plan_keep_choices", "owner_user_id"),
    ("play_purchases", "user_id"),
    ("apple_purchases", "user_id"),
    ("push_tokens", "user_id"),
    ("record_attachments", "uploaded_by"),
    ("record_instructions", "created_by"),  # credited to the record owner
    ("records", "owner_user_id"),
    ("recovery_codes", "user_id"),
    ("recovery_packages", "user_id"),
    ("recovery_sessions", "user_id"),
    ("reminder_dispatches", "user_id"),
    ("share_grants", "recipient_user_id"),
    ("tijori_handles", "user_id"),
    ("upload_sessions", "user_id"),  # ADR-023: unfinished uploads dropped
    ("user_keys", "user_id"),
}


def test_every_column_pointing_at_a_user_is_handled():
    from app.models import Base

    found = {
        (t.name, c.name)
        for t in Base.metadata.sorted_tables
        for c in t.columns
        for fk in c.foreign_keys
        if fk.target_fullname == "users.id"
    }
    assert found == HANDLED_USER_COLUMNS


def test_a_lived_in_account_is_deleted(client):
    """Backup codes, a device list, recovery and link sessions, check-ins,
    and a task and instruction in someone else's family: the account goes,
    the other family keeps its task and instruction."""
    from datetime import datetime, timedelta, timezone

    from app.models import (
        CheckinAnswer,
        DeviceList,
        LinkSession,
        ObjectCrypto,
        RecordInstruction,
        RecoveryCode,
        RecoverySession,
    )

    owner = make_user(client, "lived.owner@example.com")
    member = make_user(client, "lived.member@example.com")
    fam, owner_rec = _family_with_record(client, owner, "Owner home")
    client.post(
        f"/api/v1/families/{fam}/members",
        json={"user_email": "lived.member@example.com", "role": "member"},
        headers=owner["headers"],
    )
    own_fam, own_rec = _family_with_record(client, member, "Member home")
    task = client.post(
        f"/api/v1/records/{own_rec}/activities",
        json={"kind": "Task", "content": SEALED}, headers=member["headers"],
    ).json()["id"]

    db = _db(client)
    mid, now = member["id"], datetime.now(timezone.utc)
    crypto = ObjectCrypto(nonce=b"n" * 12, alg="AES-256-GCM")
    db.add(crypto)
    db.flush()
    owner_task = Activity(record_id=owner_rec, kind="Task", assignee_user_id=mid,
                          approved_by=mid)
    instruction = RecordInstruction(record_id=owner_rec, created_by=mid,
                                    ciphertext=b"sealed", crypto_id=crypto.id)
    db.add_all([
        owner_task,
        instruction,
        RecoveryCode(user_id=mid, lookup_id="lookup-" + mid[:8]),
        RecoverySession(user_id=mid, email_otp_hash="h", mobile_otp_hash="h",
                        otp_expires_at=now + timedelta(minutes=5)),
        LinkSession(user_id=mid, device_id="d1", device_public_key=b"k", code_hash="c",
                    expires_at=now + timedelta(minutes=5)),
        DeviceList(user_id=mid, version=1, payload="{}", signature=b"s"),
        CheckinAnswer(family_id=fam, user_id=mid, day="2026-12-05", answer="covered"),
        CheckinAnswer(family_id=own_fam, user_id=mid, day="2026-12-05", answer="check",
                      activity_id=task),
        # The owner's check-in opened the member's task.
        CheckinAnswer(family_id=fam, user_id=owner["id"], day="2026-12-05",
                      answer="check", activity_id=task),
    ])
    db.commit()
    owner_task_id, instruction_id = owner_task.id, instruction.id

    r = _delete(client, member)
    assert r.status_code == 200, r.text
    assert r.json() == {"deleted": True, "records_deleted": 1, "families_deleted": 1}

    db = _db(client)
    assert db.get(User, mid) is None
    for model in (RecoveryCode, RecoverySession, LinkSession, DeviceList, CheckinAnswer):
        assert _count(db, model, model.user_id == mid) == 0, model.__name__
    assert db.get(Family, own_fam) is None
    # The owner's family keeps its task and instruction, without the member.
    kept = db.get(Activity, owner_task_id)
    assert (kept.assignee_user_id, kept.approved_by) == (None, None)
    assert db.get(RecordInstruction, instruction_id).created_by == owner["id"]
    # The owner's check-in answer stays; the deleted task is just unlinked.
    left = db.scalars(select(CheckinAnswer).where(CheckinAnswer.user_id == owner["id"])).one()
    assert left.activity_id is None
    assert client.get("/api/v1/audit/verify", headers=owner["headers"]).json()["intact"] is True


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
