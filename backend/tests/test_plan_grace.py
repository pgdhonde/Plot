"""The grace period (ADR-018 phase 3a): what a smaller plan doesn't keep is
view-only for 30 days, the family owner chooses what to keep, people are
told (counts only), and nothing is deleted in this phase."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from app.core.config import get_settings
from app.core.db import get_db
from app.models import (
    AccountPlan,
    AuditEvent,
    PlanKeepChoice,
    Record,
    ReminderDispatch,
    ShareGrant,
    User,
)
from app.services import google_play, plans
from tests.conftest import make_user
from tests.test_play_billing import FakeGoogle, _sub, _verify
from tests.test_plans import _family, _person, _record, _upload


@pytest.fixture
def plans_on(monkeypatch):
    settings = get_settings()
    monkeypatch.setattr(settings, "plans_enforced", True)
    monkeypatch.setattr(settings, "plans_launched_on", "2020-01-01")


@pytest.fixture
def owner(client):
    u = make_user(client, "owner@example.com")
    u["email"] = "owner@example.com"
    return u


@pytest.fixture
def sent(monkeypatch):
    """Every push and email text, instead of sending them."""
    out: list[tuple[str, str]] = []
    monkeypatch.setattr("app.services.push.notify_user",
                        lambda db, uid, kind, body=None: out.append((uid, body)))
    monkeypatch.setattr("app.services.notifications.send_email",
                        lambda to, subject, text, html=None: out.append((to, text)))
    return out


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _end_trial(client, u):
    """The trial ended yesterday; the next look at the plan moves it on."""
    db = _db(client)
    row = plans.account_plan(db, db.get(User, u["id"]))
    row.ends_at = datetime.now(timezone.utc) - timedelta(days=1)
    db.commit()
    return client.get("/api/v1/plan", headers=u["headers"]).json()


def _grace(client, u, expect=200):
    r = client.get("/api/v1/plan/grace", headers=u["headers"])
    assert r.status_code == expect, r.text
    return r.json()


def _keep(client, u, records=(), files=()):
    return client.put("/api/v1/plan/keep", json={"records": list(records), "files": list(files)},
                      headers=u["headers"])


def _view_only(client, u, fam):
    rows = client.get(f"/api/v1/families/{fam}/records", headers=u["headers"]).json()
    return {r["id"] for r in rows if r["view_only"]}


# ---------------------------------------------------------------------------


def test_trial_end_starts_a_30_day_grace_period(client, owner, plans_on):
    fam = _family(client, owner)
    banks = [_record(client, owner, fam, "bank") for _ in range(4)]
    pets = _record(client, owner, fam, "pets")

    out = _end_trial(client, owner)
    assert (out["plan"], out["state"], out["grace_from_plan"]) == ("free", "grace", "trial")
    left = datetime.fromisoformat(out["grace_ends_at"]) - datetime.now(timezone.utc)
    assert timedelta(days=29) < left <= timedelta(days=30)
    assert out["at_risk"] == {"records": 2, "categories": 2, "files": 0, "storage_mb": 0}
    # The newest Bank record and Pets are marked view-only; the oldest 3 aren't.
    assert _view_only(client, owner, fam) == {banks[3], pets}
    one = client.get(f"/api/v1/records/{pets}", headers=owner["headers"]).json()
    assert one["view_only"] is True
    events = _db(client).scalars(select(AuditEvent).where(AuditEvent.type == "plan.grace_start"))
    assert len(events.all()) == 1


def test_nothing_outside_means_no_grace(client, owner, plans_on):
    fam = _family(client, owner)
    _record(client, owner, fam, "bank")
    out = _end_trial(client, owner)
    assert (out["plan"], out["state"], out["grace_ends_at"]) == ("free", "ended", None)
    _grace(client, owner, expect=409)


def test_off_changes_nothing(client, owner):
    fam = _family(client, owner)
    rec = _record(client, owner, fam, "crypto")
    assert _view_only(client, owner, fam) == set()
    assert client.get(f"/api/v1/records/{rec}", headers=owner["headers"]).json()[
        "view_only"] is False
    _grace(client, owner, expect=409)
    assert _keep(client, owner, [rec]).status_code == 409
    assert plans.move_plans_on(_db(client)) == 0


def test_the_owner_chooses_which_records_to_keep(client, owner, plans_on):
    fam = _family(client, owner)
    banks = [_record(client, owner, fam, "bank") for _ in range(5)]
    pets = _record(client, owner, fam, "pets")
    _end_trial(client, owner)

    view = _grace(client, owner)
    rows = {r["id"]: r for r in view["families"][0]["records"]}
    assert [rows[b]["kept"] for b in banks] == [True, True, True, False, False]
    assert rows[pets]["keepable"] is False

    # Keep the two newest Bank records: they fill first, then the oldest.
    r = _keep(client, owner, [banks[3], banks[4]])
    assert r.status_code == 200, r.text
    rows = {x["id"]: x for x in r.json()["families"][0]["records"]}
    assert [rows[b]["kept"] for b in banks] == [True, False, False, True, True]
    assert _view_only(client, owner, fam) == {banks[1], banks[2], pets}
    # The server follows the choice when editing.
    ok = client.patch(f"/api/v1/records/{banks[4]}", json={"title_meta": "x"},
                      headers=owner["headers"])
    assert ok.status_code == 200
    no = client.patch(f"/api/v1/records/{banks[1]}", json={"title_meta": "x"},
                      headers=owner["headers"])
    assert no.status_code == 402

    # Not allowed: a category Free doesn't include, or more than 3.
    r = _keep(client, owner, [pets])
    assert r.status_code == 422 and "isn't included" in r.json()["detail"]
    r = _keep(client, owner, banks[:4])
    assert r.status_code == 422 and "up to 3" in r.json()["detail"]
    # A failed choice leaves the last good one in place.
    assert _view_only(client, owner, fam) == {banks[1], banks[2], pets}


def test_only_the_family_owner_chooses(client, owner, plans_on):
    fam = _family(client, owner)
    member = make_user(client, "member@example.com")
    assert _person(client, owner, fam, "member@example.com", "family").status_code == 201
    banks = [_record(client, owner, fam, "bank") for _ in range(4)]
    _end_trial(client, owner)
    # The member has no grace of their own, and can't pick the owner's records.
    assert _keep(client, member, [banks[3]]).status_code == 409
    # The owner can't choose records from a family they don't own.
    other = make_user(client, "other@example.com")
    theirs = _record(client, other, _family(client, other), "bank")
    assert _keep(client, owner, [theirs]).status_code == 404
    assert _keep(client, owner, [banks[3]]).status_code == 200


def test_documents_on_free_are_all_outside(client, owner, plans_on):
    fam = _family(client, owner)
    bank = _record(client, owner, fam, "bank")
    pets = _record(client, owner, fam, "pets")
    f1 = _upload(client, owner, bank, size=100).json()["id"]
    _upload(client, owner, pets, size=100)
    out = _end_trial(client, owner)
    # Free has no storage: both files go, the Bank record stays.
    assert out["at_risk"]["files"] == 2 and out["at_risk"]["records"] == 1
    r = _keep(client, owner, [bank], [f1])
    assert r.status_code == 422 and "doesn't include document storage" in r.json()["detail"]


def test_documents_within_base_storage(client, owner, plans_on, monkeypatch):
    monkeypatch.setitem(plans.PLANS, "base", plans.PLANS["base"].__class__(
        **{**plans.PLANS["base"].__dict__, "storage_bytes": 150}))
    fam = _family(client, owner)
    bank = _record(client, owner, fam, "bank")
    pets = _record(client, owner, fam, "pets")
    old = _upload(client, owner, bank, size=100).json()["id"]
    new = _upload(client, owner, bank, size=100).json()["id"]
    on_pets = _upload(client, owner, pets, size=10).json()["id"]

    db = _db(client)
    user = db.get(User, owner["id"])
    row = plans.account_plan(db, user)
    row.plan, row.state, row.source = "base", "active", "granted"
    plans.update_grace(db, user, row, from_plan="trial")
    db.commit()

    view = _grace(client, owner)
    files = {f["id"]: f["kept"] for f in view["families"][0]["files"]}
    assert files == {old: True, new: False, on_pets: False}  # oldest first; Pets isn't in Base
    r = _keep(client, owner, [], [new])
    assert r.status_code == 200, r.text
    files = {f["id"]: f["kept"] for f in r.json()["families"][0]["files"]}
    assert files == {old: False, new: True, on_pets: False}
    assert _keep(client, owner, [], [old, new]).status_code == 422  # 200 bytes > 150
    r = _keep(client, owner, [], [on_pets])
    assert r.status_code == 422 and "records that are kept" in r.json()["detail"]


def test_downgrade_preview_counts(client, owner, plans_on):
    fam = _family(client, owner)
    for category in ("bank", "pets", "pets", "crypto"):
        _record(client, owner, fam, category, expect=201 if category != "crypto" else 402)
    r = client.get("/api/v1/plan/preview", params={"plan": "base"}, headers=owner["headers"])
    assert r.json() == {"plan": "base", "records": 2, "categories": ["pets"], "files": 0,
                        "storage_mb": 0}
    r = client.get("/api/v1/plan/preview", params={"plan": "gold"}, headers=owner["headers"])
    assert r.status_code == 422


def test_subscribing_during_grace_ends_it(client, owner, plans_on, monkeypatch):
    google = FakeGoogle()
    monkeypatch.setattr(google_play, "client", google)
    owner["account_id"] = plans.play_account_id(_db(client).get(User, owner["id"]))
    fam = _family(client, owner)
    _record(client, owner, fam, "pets")
    banks = [_record(client, owner, fam, "bank") for _ in range(4)]
    _end_trial(client, owner)
    assert _keep(client, owner, [banks[3]]).status_code == 200

    google.subs["tok-grace-aaaa"] = _sub(owner, "tijori_premium")
    out = _verify(client, owner, "tok-grace-aaaa").json()
    assert (out["plan"], out["state"], out["grace_ends_at"]) == ("premium", "active", None)
    assert _view_only(client, owner, fam) == set()
    assert _db(client).scalars(select(PlanKeepChoice)).all() == []


def test_a_smaller_plan_keeps_the_first_deletion_date(client, owner, plans_on, monkeypatch):
    google = FakeGoogle()
    monkeypatch.setattr(google_play, "client", google)
    owner["account_id"] = plans.play_account_id(_db(client).get(User, owner["id"]))
    fam = _family(client, owner)
    pets = _record(client, owner, fam, "pets")
    friends = _record(client, owner, fam, "friends")
    first = _end_trial(client, owner)["grace_ends_at"]
    # Base keeps Friends but not Pets: still in grace, same date.
    google.subs["tok-base-grace"] = _sub(owner, "tijori_base")
    out = _verify(client, owner, "tok-base-grace", "tijori_base").json()
    assert (out["plan"], out["grace_ends_at"]) == ("base", first)
    assert _view_only(client, owner, fam) == {pets}
    assert friends not in _view_only(client, owner, fam)


def test_notices_go_once_with_counts_only(client, owner, plans_on, sent):
    fam = _family(client, owner)
    member = make_user(client, "member@example.com")
    friend = make_user(client, "friend@example.com")
    assert _person(client, owner, fam, "member@example.com", "family").status_code == 201
    secret = "Uncle-Ravi-Locker-77"
    r = client.post("/api/v1/records", json={"family_id": fam, "category": "pets",
                                             "title_meta": secret}, headers=member["headers"])
    assert r.status_code == 201, r.text
    mine =_record(client, owner, fam, "wills")
    db = _db(client)
    db.add(ShareGrant(record_id=mine, recipient_user_id=friend["id"], field_scope=[],
                      status="active"))
    db.commit()
    _end_trial(client, owner)

    now = datetime.now(timezone.utc)
    assert plans.move_plans_on(_db(client), at=now) == 1
    result = plans.send_grace_notices(_db(client), at=now)
    assert result["sent"] == 3  # owner, member, friend
    texts = {who: text for who, text in sent}
    assert "2 records in 2 categories" in texts[owner["id"]]
    assert "1 record you added to a family" in texts[member["id"]]
    assert "1 record shared with you" in texts[friend["id"]]
    assert all(secret not in t for _, t in sent)
    # Re-running sends nothing new.
    sent.clear()
    assert plans.send_grace_notices(_db(client), at=now)["sent"] == 0
    assert sent == []

    # Reminders 7 and 1 days before the deletion date, to the owner.
    deletion = _db(client).get(AccountPlan, owner["id"]).grace_ends_at
    deletion = deletion if deletion.tzinfo else deletion.replace(tzinfo=timezone.utc)
    for days in (7, 1):
        sent.clear()
        at = deletion - timedelta(days=days)
        assert plans.send_grace_notices(_db(client), at=at)["sent"] == 1
        assert {who for who, _ in sent} == {owner["id"], owner["email"]}
    kinds = {d.kind for d in _db(client).scalars(select(ReminderDispatch))}
    assert {plans.final_warning_kind(deletion, 7), plans.final_warning_kind(deletion, 1)} <= kinds
    # Once each, even if the job runs again on later days.
    sent.clear()
    assert plans.send_grace_notices(_db(client), at=deletion)["sent"] == 0


def test_grace_ends_when_nothing_is_left_outside(client, owner, plans_on):
    fam = _family(client, owner)
    pets = _record(client, owner, fam, "pets")
    _end_trial(client, owner)
    assert client.delete(f"/api/v1/records/{pets}", headers=owner["headers"]).status_code == 204
    plans.move_plans_on(_db(client))
    row = _db(client).get(AccountPlan, owner["id"])
    assert (row.state, row.grace_ends_at) == ("ended", None)


def test_nothing_is_deleted_in_phase_3a(client, owner, plans_on, sent):
    fam = _family(client, owner)
    pets = _record(client, owner, fam, "pets")
    _end_trial(client, owner)
    later = datetime.now(timezone.utc) + timedelta(days=60)
    plans.move_plans_on(_db(client), at=later)
    plans.send_grace_notices(_db(client), at=later)
    assert _db(client).get(Record, pets) is not None
    assert _db(client).get(AccountPlan, owner["id"]).state == "grace"


def test_keep_choices_go_with_the_account(client, owner, plans_on):
    from app.services.account_deletion import delete_account

    fam = _family(client, owner)
    banks = [_record(client, owner, fam, "bank") for _ in range(4)]
    _end_trial(client, owner)
    assert _keep(client, owner, [banks[3]]).status_code == 200
    db = _db(client)
    delete_account(db, db.get(User, owner["id"]))
    assert _db(client).scalars(select(PlanKeepChoice)).all() == []
