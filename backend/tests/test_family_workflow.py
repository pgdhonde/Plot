"""ADR-001: instructions, assignable tasks, workflow gates, contact details,
share purpose, daily check-ins and the additive migration."""
from __future__ import annotations

import base64
import json

import pytest
from sqlalchemy import create_engine, inspect, select, text

from app.core.db import Base, get_db
from app.core.db import engine as test_engine
from app.core.migrations import downgrade, upgrade
from app.core.ratelimit import limiter
from app.crypto import envelope
from app.models import Activity, RecordInstruction
from tests.conftest import make_user


@pytest.fixture(autouse=True)
def _reset_limiter():
    limiter.reset()
    yield
    limiter.reset()


def _seal(public: bytes, payload: dict) -> tuple[dict, bytes]:
    dek = envelope.generate_dek()
    nonce, blob = envelope.aes_like_encrypt(dek, json.dumps(payload).encode())
    return {
        "ciphertext": base64.b64encode(blob).decode(),
        "nonce": base64.b64encode(nonce).decode(),
        "wrapped_dek": base64.b64encode(envelope.wrap_dek(public, dek)).decode(),
    }, dek


def _open(device, sealed: dict) -> dict:
    dek = envelope.unwrap_dek(
        device.private, device.public, base64.b64decode(sealed["wrapped_dek"])
    )
    plain = envelope.aes_like_decrypt(
        dek, base64.b64decode(sealed["nonce"]), base64.b64decode(sealed["ciphertext"])
    )
    return json.loads(plain)


def _wrap(public: bytes, dek: bytes) -> str:
    return base64.b64encode(envelope.wrap_dek(public, dek)).decode()


def _evidence(note: str, *people) -> dict:
    """Evidence sealed once and wrapped for each (user, device)."""
    dek = envelope.generate_dek()
    nonce, blob = envelope.aes_like_encrypt(dek, json.dumps({"note": note}).encode())
    return {
        "ciphertext": base64.b64encode(blob).decode(),
        "nonce": base64.b64encode(nonce).decode(),
        "wraps": {u["id"]: _wrap(u["device"].public, dek) for u in people},
    }


def _setup(client):
    owner = make_user(client, "owner.flow@example.com")
    helper = make_user(client, "rohan.flow@example.com")
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=owner["headers"]
    ).json()["id"]
    rec = client.post(
        "/api/v1/records",
        json={"family_id": fam, "category": "property", "title_meta": "Dadar flat"},
        headers=owner["headers"],
    ).json()["id"]
    contact = client.post(
        f"/api/v1/families/{fam}/contacts",
        json={"email": "rohan.flow@example.com", "name": "Rohan", "relation": "family"},
        headers=owner["headers"],
    ).json()
    return owner, helper, fam, rec, contact


def _step(client, owner, rec, title="Find the sale deed", **extra):
    content, dek = _seal(owner["device"].public, {"title": title, "notes": ""})
    r = client.post(
        f"/api/v1/records/{rec}/activities",
        json={"kind": "Task", "content": content, **extra},
        headers=owner["headers"],
    )
    assert r.status_code == 201, r.text
    return r.json(), dek


def test_instruction_is_sealed_and_owner_only(client):
    owner, helper, fam, rec, _ = _setup(client)
    content, _ = _seal(owner["device"].public, {"instruction": "KEEP the Dadar house"})
    r = client.put(
        f"/api/v1/records/{rec}/instruction",
        json={"content": content, "review_on": "2026-12-01"},
        headers=owner["headers"],
    )
    assert r.status_code == 200, r.text
    ins = r.json()
    assert _open(owner["device"], ins["content"])["instruction"] == "KEEP the Dadar house"
    assert ins["review_on"] == "2026-12-01"

    stored = next(client.app.dependency_overrides[get_db]()).scalars(
        select(RecordInstruction)
    ).one()
    assert b"Dadar" not in stored.ciphertext

    # Updating replaces it; still one per record.
    content2, _ = _seal(owner["device"].public, {"instruction": "SELL after review"})
    client.put(f"/api/v1/records/{rec}/instruction", json={"content": content2},
               headers=owner["headers"])
    got = client.get(f"/api/v1/records/{rec}/instruction", headers=owner["headers"]).json()
    assert _open(owner["device"], got["content"])["instruction"] == "SELL after review"
    listed = client.get(f"/api/v1/families/{fam}/instructions", headers=owner["headers"])
    assert len(listed.json()) == 1

    # Others can't read or change it.
    assert client.get(
        f"/api/v1/records/{rec}/instruction", headers=helper["headers"]
    ).status_code == 404
    assert client.put(
        f"/api/v1/records/{rec}/instruction", json={"content": content2},
        headers=helper["headers"],
    ).status_code == 404

    # Deleting keeps its steps as ordinary tasks.
    step, _ = _step(client, owner, rec, instruction_id=got["id"])
    assert client.delete(
        f"/api/v1/records/{rec}/instruction", headers=owner["headers"]
    ).status_code == 204
    acts = client.get(f"/api/v1/records/{rec}/activities", headers=owner["headers"]).json()
    assert acts[0]["id"] == step["id"] and acts[0]["instruction_id"] is None


def test_step_gates_evidence_and_reviewed_categories(client):
    owner, _, _, rec, _ = _setup(client)
    step, _ = _step(client, owner, rec, requires=["legal", "loans"])
    assert step["stage"] == "planned" and step["requires"] == ["legal", "loans"]
    url = f"/api/v1/activities/{step['id']}"

    # No approval without evidence.
    r = client.patch(url, json={"stage": "done"}, headers=owner["headers"])
    assert r.status_code == 422 and "evidence" in r.json()["detail"]
    # ...nor review.
    assert client.patch(url, json={"stage": "review"}, headers=owner["headers"]).status_code == 422

    r = client.patch(url, json={"evidence": _evidence("Deed in locker 4", owner)},
                     headers=owner["headers"])
    assert r.status_code == 200, r.text
    assert _open(owner["device"], r.json()["evidence"])["note"] == "Deed in locker 4"

    # Linked categories still pending.
    r = client.patch(url, json={"stage": "done"}, headers=owner["headers"])
    assert r.status_code == 422 and "legal" in r.json()["detail"]
    # Only listed categories can be acknowledged.
    assert client.patch(url, json={"reviewed": ["tax"]},
                        headers=owner["headers"]).status_code == 422

    client.patch(url, json={"reviewed": ["legal", "loans"]}, headers=owner["headers"])
    r = client.patch(url, json={"stage": "done"}, headers=owner["headers"])
    assert r.status_code == 200, r.text
    done = r.json()
    assert done["status"] == "Done" and done["approved_by"] == owner["id"]

    # Reopening clears the approval.
    r = client.patch(url, json={"stage": "doing"}, headers=owner["headers"]).json()
    assert r["status"] == "Open" and r["approved_by"] is None


def test_plain_tasks_still_complete_with_status(client):
    owner, _, _, rec, _ = _setup(client)
    task, _ = _step(client, owner, rec, title="Pay society dues")
    r = client.patch(f"/api/v1/activities/{task['id']}", json={"status": "Done"},
                     headers=owner["headers"]).json()
    assert r["status"] == "Done" and r["stage"] == "done"


def test_assignee_sees_only_the_task_and_cannot_approve(client):
    owner, helper, fam, rec, _ = _setup(client)
    step, dek = _step(client, owner, rec)
    other, _ = _step(client, owner, rec, title="Private task")
    base = f"/api/v1/activities/{step['id']}"

    found = client.post(f"{base}/assignee-lookup", json={"email": "rohan.flow@example.com"},
                        headers=owner["headers"])
    assert found.status_code == 200, found.text
    public = base64.b64decode(found.json()["public_key"])

    # The task's key must be re-wrapped for them.
    assert client.put(f"{base}/assignee", json={"email": "rohan.flow@example.com"},
                      headers=owner["headers"]).status_code == 422
    r = client.put(
        f"{base}/assignee",
        json={"email": "rohan.flow@example.com", "content_wrapped_dek": _wrap(public, dek)},
        headers=owner["headers"],
    )
    assert r.status_code == 200, r.text
    assert r.json()["stage"] == "assigned" and r.json()["assignee_user_id"] == helper["id"]

    mine = client.get("/api/v1/activities/assigned", headers=helper["headers"]).json()
    assert [a["id"] for a in mine] == [step["id"]]
    assert _open(helper["device"], mine[0]["content"])["title"] == "Find the sale deed"
    assert mine[0]["mine"] is False and mine[0]["record_title"] == "Dadar flat"
    # Not the record, not other tasks.
    assert client.get(f"/api/v1/records/{rec}", headers=helper["headers"]).status_code == 404
    assert client.patch(f"/api/v1/activities/{other['id']}", json={"stage": "doing"},
                        headers=helper["headers"]).status_code == 404

    # They can work it up to review, with evidence both can read.
    assert client.patch(base, json={"stage": "doing"}, headers=helper["headers"]).status_code == 200
    assert client.patch(base, json={"evidence": _evidence("x", helper)},
                        headers=helper["headers"]).status_code == 422  # owner can't read
    r = client.patch(base, json={"evidence": _evidence("Got the NOC", owner, helper),
                                 "stage": "review"}, headers=helper["headers"])
    assert r.status_code == 200, r.text
    # ...but not approve, nor change owner-only fields.
    assert client.patch(base, json={"stage": "done"}, headers=helper["headers"]).status_code == 403
    assert client.patch(base, json={"priority": "High"},
                        headers=helper["headers"]).status_code == 403

    owner_view = client.get(f"/api/v1/records/{rec}/activities", headers=owner["headers"]).json()
    seen = next(a for a in owner_view if a["id"] == step["id"])
    assert _open(owner["device"], seen["evidence"])["note"] == "Got the NOC"
    assert client.patch(base, json={"stage": "done"}, headers=owner["headers"]).status_code == 200

    # New content while assigned must be wrapped for them too.
    content, new_dek = _seal(owner["device"].public, {"title": "Renamed", "notes": ""})
    assert client.patch(base, json={"content": content},
                        headers=owner["headers"]).status_code == 422
    r = client.patch(base, json={"content": content,
                                 "content_wraps": {helper["id"]: _wrap(public, new_dek)}},
                     headers=owner["headers"])
    assert r.status_code == 200, r.text
    mine = client.get("/api/v1/activities/assigned", headers=helper["headers"]).json()
    assert _open(helper["device"], mine[0]["content"])["title"] == "Renamed"

    # Unassigning takes the keys back.
    client.put(f"{base}/assignee", json={"email": None}, headers=owner["headers"])
    assert client.get("/api/v1/activities/assigned", headers=helper["headers"]).json() == []


def test_only_the_familys_people_with_accounts_can_be_assigned(client):
    owner, _, fam, rec, _ = _setup(client)
    make_user(client, "stranger.flow@example.com")
    step, _ = _step(client, owner, rec)
    base = f"/api/v1/activities/{step['id']}"
    r = client.post(f"{base}/assignee-lookup", json={"email": "stranger.flow@example.com"},
                    headers=owner["headers"])
    assert r.status_code == 403
    client.post(f"/api/v1/families/{fam}/contacts",
                json={"email": "noaccount@example.com", "relation": "trusted"},
                headers=owner["headers"])
    r = client.post(f"{base}/assignee-lookup", json={"email": "noaccount@example.com"},
                    headers=owner["headers"])
    assert r.status_code == 404


def test_removing_a_contact_takes_back_their_tasks(client):
    owner, helper, fam, rec, contact = _setup(client)
    step, dek = _step(client, owner, rec, helper_contact_id=contact["id"])
    assert step["helper_contact_id"] == contact["id"]
    base = f"/api/v1/activities/{step['id']}"
    public = base64.b64decode(client.post(
        f"{base}/assignee-lookup", json={"email": "rohan.flow@example.com"},
        headers=owner["headers"]).json()["public_key"])
    client.put(f"{base}/assignee", json={"email": "rohan.flow@example.com",
                                         "content_wrapped_dek": _wrap(public, dek)},
               headers=owner["headers"])
    client.delete(f"/api/v1/families/{fam}/contacts/{contact['id']}", headers=owner["headers"])
    assert client.get("/api/v1/activities/assigned", headers=helper["headers"]).json() == []
    acts = client.get(f"/api/v1/records/{rec}/activities", headers=owner["headers"]).json()
    assert acts[0]["assignee_user_id"] is None and acts[0]["helper_contact_id"] is None


def test_contact_details_are_sealed_for_the_writer(client):
    owner, helper, fam, _, contact = _setup(client)
    details, _ = _seal(owner["device"].public, {"phone": "+91 98200 00000", "fee": 2500})
    r = client.put(f"/api/v1/families/{fam}/contacts/{contact['id']}/details",
                   json={"details": details}, headers=owner["headers"])
    assert r.status_code == 200, r.text
    people = client.get(f"/api/v1/families/{fam}/contacts", headers=owner["headers"]).json()
    assert _open(owner["device"], people[0]["details"])["phone"] == "+91 98200 00000"
    # Only the family's owner manages its people (ADR-011).
    assert client.put(f"/api/v1/families/{fam}/contacts/{contact['id']}/details",
                      json={"details": None}, headers=helper["headers"]).status_code == 403
    client.put(f"/api/v1/families/{fam}/contacts/{contact['id']}/details",
               json={"details": None}, headers=owner["headers"])
    people = client.get(f"/api/v1/families/{fam}/contacts", headers=owner["headers"]).json()
    assert people[0]["details"] is None


def test_share_purpose(client):
    from tests.test_sharing_by_email import _setup as share_setup, _share

    owner, _, rec = share_setup(client)
    r = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"],
               purpose="insurance_claim")
    assert r.status_code == 201 and r.json()["purpose"] == "insurance_claim"
    r = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"], purpose="gossip")
    assert r.status_code == 422


def test_daily_checkin(client):
    owner, helper, fam, rec, _ = _setup(client)
    task, _ = _step(client, owner, rec, title="Check: originals")
    url = f"/api/v1/families/{fam}/checkins"
    r = client.post(url, json={"day": "2026-10-20", "category_id": "property",
                               "answer": "covered"}, headers=owner["headers"])
    assert r.status_code == 200, r.text
    r = client.post(url, json={"day": "2026-10-20", "category_id": "property",
                               "answer": "check", "activity_id": task["id"]},
                    headers=owner["headers"])
    got = client.get(url, headers=owner["headers"]).json()
    assert len(got) == 1 and got[0]["answer"] == "check" and got[0]["activity_id"] == task["id"]
    assert client.post(url, json={"day": "2026-10-20", "answer": "maybe"},
                       headers=owner["headers"]).status_code == 422
    # A family member sees only their own check-ins (ADR-011).
    assert client.get(url, headers=helper["headers"]).json() == []


@pytest.fixture
def old_database():
    """An empty area (schema) of the test database standing in for an
    older Tijori database."""
    with test_engine.begin() as conn:
        conn.execute(text("DROP SCHEMA IF EXISTS migration_check CASCADE"))
        conn.execute(text("CREATE SCHEMA migration_check"))
    engine = create_engine(test_engine.url, future=True,
                           connect_args={"options": "-csearch_path=migration_check"})
    yield engine
    engine.dispose()
    with test_engine.begin() as conn:
        conn.execute(text("DROP SCHEMA migration_check CASCADE"))


def test_migration_adds_columns_to_an_old_database(old_database):
    engine = old_database
    with engine.begin() as conn:
        conn.execute(text(
            "CREATE TABLE activities (id VARCHAR PRIMARY KEY, record_id VARCHAR, kind VARCHAR,"
            " priority VARCHAR, due VARCHAR, assignee_meta VARCHAR, status VARCHAR,"
            " title_meta VARCHAR, ciphertext BYTEA, crypto_id VARCHAR,"
            " created_at TIMESTAMP WITH TIME ZONE)"
        ))
        conn.execute(text(
            "CREATE TABLE share_grants (id VARCHAR PRIMARY KEY, record_id VARCHAR,"
            " recipient_user_id VARCHAR, field_scope JSON, expires_at VARCHAR,"
            " status VARCHAR, created_at TIMESTAMP WITH TIME ZONE)"
        ))
        conn.execute(text(
            "INSERT INTO activities (id, record_id, kind, priority, status)"
            " VALUES ('a1', 'r1', 'Task', 'Medium', 'Done'), ('a2', 'r1', 'Task', 'Low', 'Open')"
        ))
    # As at startup: new tables first (the old two are kept), then columns.
    Base.metadata.create_all(bind=engine)

    added = upgrade(engine)
    assert "activities.stage" in added and "share_grants.purpose" in added
    assert upgrade(engine) == []  # idempotent
    with engine.connect() as conn:
        stages = dict(conn.execute(text("SELECT id, stage FROM activities")).all())
    assert stages == {"a1": "done", "a2": "planned"}

    downgrade(engine)
    insp = inspect(engine)
    cols = {c["name"] for c in insp.get_columns("activities")}
    assert "stage" not in cols and "evidence_ciphertext" not in cols
    assert not insp.has_table("link_sessions")
    assert Activity.__tablename__ == "activities"
