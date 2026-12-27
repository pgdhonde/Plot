"""Plans and limits (ADR-018 phase 1): trial, grant, server-side limits,
view-only records, and no change at all while plans are off."""
from __future__ import annotations

import base64
import os
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from app.core.config import get_settings
from app.core.db import get_db
from app.crypto import envelope
from app.models import AccountPlan, AuditEvent, Record, User
from app.services import plans
from tests.conftest import make_user


@pytest.fixture
def plans_on(monkeypatch):
    settings = get_settings()
    monkeypatch.setattr(settings, "plans_enforced", True)
    # Everyone in these tests signs up after launch: they get the trial.
    monkeypatch.setattr(settings, "plans_launched_on", "2020-01-01")


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _family(client, u, expect=201):
    r = client.post("/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"])
    assert r.status_code == expect, r.text
    return r.json().get("id")


def _record(client, u, fam, category="property", expect=201):
    r = client.post("/api/v1/records", json={"family_id": fam, "category": category},
                    headers=u["headers"])
    assert r.status_code == expect, r.text
    return r.json().get("id") if expect == 201 else r.json()["detail"]


def _seal(device, data: bytes) -> dict:
    dek = envelope.generate_dek()
    nonce, blob = envelope.aes_like_encrypt(dek, data)
    return {
        "ciphertext": base64.b64encode(blob).decode(),
        "nonce": base64.b64encode(nonce).decode(),
        "wrapped_dek": base64.b64encode(envelope.wrap_dek(device.public, dek)).decode(),
    }


def _upload(client, u, rec, size=64):
    content = os.urandom(size)
    return client.post(f"/api/v1/records/{rec}/attachments", json={
        "kind": "bill", "mime_type": "image/jpeg", "size_bytes": len(content),
        "name": _seal(u["device"], b"bill.jpg"), "content": _seal(u["device"], content),
    }, headers=u["headers"])


def _person(client, u, fam, email, relation):
    return client.post(f"/api/v1/families/{fam}/contacts", json={
        "email": email, "name": "Someone", "relation": relation, "relationship": "Friend",
    }, headers=u["headers"])


def _set_plan(client, u, plan, state="active", ends_in_days=365):
    db = _db(client)
    user = db.scalars(select(User).where(User.email == u["email"])).one()
    row = plans.account_plan(db, user)
    row.plan, row.state, row.source = plan, state, "granted"
    row.ends_at = datetime.now(timezone.utc) + timedelta(days=ends_in_days)
    db.commit()


@pytest.fixture
def user(client):
    u = make_user(client, "owner@example.com")
    u["email"] = "owner@example.com"
    return u


# ---------------------------------------------------------------------------


def test_off_by_default_nothing_changes(client, user):
    fam = _family(client, user)
    for category in ("pets", "crypto", "memories"):
        _record(client, user, fam, category)
    for _ in range(5):
        _record(client, user, fam, "bank")
    assert _upload(client, user, _record(client, user, fam, "bank")).status_code == 201
    out = client.get("/api/v1/plan", headers=user["headers"]).json()
    assert out["enforced"] is False and out["plan"] is None
    assert [p["id"] for p in out["catalogue"]] == plans.PLAN_ORDER
    assert _db(client).scalars(select(AccountPlan)).all() == []


def test_new_account_gets_the_trial(client, user, plans_on):
    out = client.get("/api/v1/plan", headers=user["headers"]).json()
    assert out["enforced"] is True
    assert (out["plan"], out["state"], out["source"]) == ("premium", "trial", "trial")
    limits = out["limits"]
    assert (limits["family_members"], limits["trusted_contacts"]) == (2, 3)
    assert limits["storage_bytes"] == 300 * plans.MB
    ends = datetime.fromisoformat(out["ends_at"])
    assert timedelta(days=59) < ends - datetime.now(timezone.utc) <= timedelta(days=60)
    events = _db(client).scalars(select(AuditEvent).where(AuditEvent.type == "plan.start"))
    assert len(events.all()) == 1


def test_accounts_from_before_launch_get_a_year_of_super_premium(
    client, user, plans_on, monkeypatch
):
    monkeypatch.setattr(get_settings(), "plans_launched_on", "2999-01-01")
    out = client.get("/api/v1/plan", headers=user["headers"]).json()
    assert (out["plan"], out["state"], out["source"]) == ("super_premium", "active", "granted")
    assert out["ends_at"].startswith("2999-12-31") or out["ends_at"].startswith("3000-01-01")


def test_public_switch_needs_no_sign_in(client, monkeypatch):
    r = client.get("/api/v1/plan/public")
    assert r.status_code == 200 and r.json() == {
        "enforced": False, "trial_days": 60, "play_cancel_on_delete": False,
        "apple_iap": False}
    monkeypatch.setattr(get_settings(), "plans_enforced", True)
    monkeypatch.setattr(get_settings(), "plans_launched_on", "2020-01-01")
    monkeypatch.setattr(get_settings(), "play_cancel_on_delete", "on")
    out = client.get("/api/v1/plan/public").json()
    assert out["enforced"] is True and out["play_cancel_on_delete"] is True


def test_on_without_a_launch_day_stays_off(client, user, monkeypatch):
    monkeypatch.setattr(get_settings(), "plans_enforced", True)
    monkeypatch.setattr(get_settings(), "plans_launched_on", "")
    fam = _family(client, user)
    _record(client, user, fam, "crypto")
    assert client.get("/api/v1/plan", headers=user["headers"]).json()["enforced"] is False


def test_trial_includes_premium_categories_not_super(client, user, plans_on):
    fam = _family(client, user)
    _record(client, user, fam, "pets")
    _record(client, user, fam, "legal")
    detail = _record(client, user, fam, "crypto", expect=402)
    assert "Crypto assets isn't included in the Premium plan" in detail


def test_free_plan_three_categories_three_records(client, user, plans_on):
    fam = _family(client, user)
    _set_plan(client, user, "free")
    for _ in range(3):
        _record(client, user, fam, "bank")
    assert "up to 3 records" in _record(client, user, fam, "bank", expect=402)
    _record(client, user, fam, "savings")  # follows Bank accounts
    assert "isn't included" in _record(client, user, fam, "friends", expect=402)


def test_trial_end_moves_to_free_and_extra_records_become_view_only(client, user, plans_on):
    fam = _family(client, user)
    banks = [_record(client, user, fam, "bank") for _ in range(4)]
    pets = _record(client, user, fam, "pets")
    _set_plan(client, user, "premium", state="trial", ends_in_days=-1)

    out = client.get("/api/v1/plan", headers=user["headers"]).json()
    # Something is outside Free, so the grace period starts (phase 3).
    assert (out["plan"], out["state"]) == ("free", "grace")
    assert out["grace_from_plan"] == "trial" and out["grace_ends_at"]

    # The oldest 3 Bank records can still be changed; the 4th and Pets can't.
    ok = client.patch(f"/api/v1/records/{banks[0]}", json={"title_meta": "Main"},
                      headers=user["headers"])
    assert ok.status_code == 200
    for rec in (banks[3], pets):
        r = client.patch(f"/api/v1/records/{rec}", json={"title_meta": "x"},
                         headers=user["headers"])
        assert r.status_code == 402 and "view-only" in r.json()["detail"]
    # Still readable and deletable: nothing is lost in phase 1.
    assert client.get(f"/api/v1/records/{pets}", headers=user["headers"]).status_code == 200
    assert client.delete(f"/api/v1/records/{pets}", headers=user["headers"]).status_code in (
        200, 204)
    assert _db(client).get(Record, banks[3]) is not None
    events = _db(client).scalars(select(AuditEvent).where(AuditEvent.type == "plan.end"))
    assert len(events.all()) == 1


def test_storage_and_upload_limits(client, user, plans_on, monkeypatch):
    fam = _family(client, user)
    rec = _record(client, user, fam, "bank")
    _set_plan(client, user, "free")
    r = _upload(client, user, rec)
    assert r.status_code == 402 and "doesn't include document upload" in r.json()["detail"]

    _set_plan(client, user, "base")
    monkeypatch.setitem(plans.PLANS, "base",
                        plans.PLANS["base"].__class__(**{**plans.PLANS["base"].__dict__,
                                                         "storage_bytes": 100}))
    assert _upload(client, user, rec, size=60).status_code == 201
    r = _upload(client, user, rec, size=60)
    assert r.status_code == 402 and "storage" in r.json()["detail"]


def test_families_and_people_limits(client, user, plans_on):
    fam = _family(client, user)
    # The trial is Premium (2 families) with 2 family members and 3 contacts.
    _family(client, user)
    assert "includes 2 families" in client.post(
        "/api/v1/families", json={"name_meta": "Third"}, headers=user["headers"]
    ).json()["detail"]
    for i in range(2):
        assert _person(client, user, fam, f"m{i}@example.com", "family").status_code == 201
    r = _person(client, user, fam, "m3@example.com", "family")
    assert r.status_code == 402 and "2 family members" in r.json()["detail"]
    for i in range(3):
        assert _person(client, user, fam, f"t{i}@example.com", "trusted").status_code == 201
    r = _person(client, user, fam, "t4@example.com", "trusted")
    assert r.status_code == 402 and "3 trusted contacts" in r.json()["detail"]


def test_link_limits(client, user, plans_on):
    fam = _family(client, user)
    source = _record(client, user, fam, "property")
    others = [_record(client, user, fam, c)
              for c in ("bank", "insurance", "loans", "tax", "wills", "legal")]

    def link(target):
        return client.post(f"/api/v1/records/{source}/links",
                           json={"to_record": target, "relationship": "related"},
                           headers=user["headers"])

    for target in others[:5]:
        assert link(target).status_code == 201, link(target).text
    r = link(others[5])
    assert r.status_code == 402 and "up to 5 categories" in r.json()["detail"]

    _set_plan(client, user, "base")
    r = link(others[0])
    assert r.status_code == 402 and "Linking records isn't included" in r.json()["detail"]


def test_members_use_the_family_owners_plan(client, user, plans_on):
    fam = _family(client, user)
    member = make_user(client, "member@example.com")
    assert _person(client, user, fam, "member@example.com", "family").status_code == 201
    _set_plan(client, user, "free")
    # The member's own trial would allow Pets; the owner's Free plan doesn't.
    r = client.post("/api/v1/records", json={"family_id": fam, "category": "pets"},
                    headers=member["headers"])
    assert r.status_code == 402


def test_plan_row_is_deleted_with_the_account(client, user, plans_on):
    client.get("/api/v1/plan", headers=user["headers"])
    from app.services.account_deletion import delete_account

    db = _db(client)
    delete_account(db, db.get(User, user["id"]))
    assert _db(client).get(AccountPlan, user["id"]) is None
