"""The deletion job (ADR-018 phase 3b). HIGH RISK: every safeguard has a
test here. Nothing is deleted unless the setting is "on", the grace period
is over, the final reminder went out a day before, Play states are final,
and the run is within the stop switch's limits."""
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
    PlayPurchase,
    Record,
    RecordAttachment,
    ShareGrant,
    User,
)
from app.services import plan_deletion, plans
from tests.conftest import make_user
from tests.test_plans import _family, _person, _record, _upload


@pytest.fixture
def plans_on(monkeypatch):
    settings = get_settings()
    monkeypatch.setattr(settings, "plans_enforced", True)
    monkeypatch.setattr(settings, "plans_launched_on", "2020-01-01")
    # A handful of test accounts: the share limit is tested on its own.
    monkeypatch.setattr(settings, "plan_deletion_max_share", 1.0)


@pytest.fixture
def deletion(monkeypatch):
    def set_mode(value):
        monkeypatch.setattr(get_settings(), "plan_deletion", value)
    set_mode("on")
    return set_mode


@pytest.fixture
def sent(monkeypatch):
    out: list[tuple[str, str]] = []
    monkeypatch.setattr("app.services.push.notify_user",
                        lambda db, uid, kind, body=None: out.append((uid, body)))
    monkeypatch.setattr("app.services.notifications.send_email",
                        lambda to, subject, text, html=None: out.append((to, text)))
    return out


_OPEN: list = []


@pytest.fixture(autouse=True)
def _close_sessions():
    """These tests open many short sessions; close them so the pool lasts."""
    yield
    while _OPEN:
        _OPEN.pop().close()


def _db(client):
    session = next(client.app.dependency_overrides[get_db]())
    _OPEN.append(session)
    return session


def _owner(client, email="owner@example.com"):
    u = make_user(client, email)
    u["email"] = email
    return u


def _end_trial(client, u):
    db = _db(client)
    row = plans.account_plan(db, db.get(User, u["id"]))
    row.ends_at = datetime.now(timezone.utc) - timedelta(days=1)
    db.commit()
    return client.get("/api/v1/plan", headers=u["headers"]).json()


def _deletion_date(client, u) -> datetime:
    value = _db(client).get(AccountPlan, u["id"]).grace_ends_at
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def _warn(client, u):
    """The daily job's notices on the day before the deletion date."""
    plans.send_grace_notices(_db(client), at=_deletion_date(client, u) - timedelta(days=1))


def _run(client, u, *, days_after=1):
    return plan_deletion.run(_db(client), at=_deletion_date(client, u) + timedelta(days=days_after))


def _exists(client, record_id):
    session = _db(client)
    try:
        return session.get(Record, record_id) is not None
    finally:
        _OPEN.remove(session)
        session.close()


def _setup(client, owner):
    """4 Bank records (Free keeps 3) and a Pets record (not in Free)."""
    fam = _family(client, owner)
    banks = [_record(client, owner, fam, "bank") for _ in range(4)]
    pets = _record(client, owner, fam, "pets")
    _end_trial(client, owner)
    return fam, banks, pets


# ---------------------------------------------------------------------------


def test_off_by_default_deletes_nothing(client, plans_on, sent):
    owner = _owner(client)
    _, banks, pets = _setup(client, owner)
    _warn(client, owner)
    assert get_settings().plan_deletion == "off"
    assert _run(client, owner).mode == "off"
    assert _exists(client, pets) and _exists(client, banks[3])


def test_an_unknown_setting_counts_as_off(client, plans_on, deletion, sent):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    _warn(client, owner)
    deletion("yes please")
    assert _run(client, owner).mode == "off"
    assert _exists(client, pets)


def test_nothing_while_plans_are_off(client, plans_on, deletion, sent, monkeypatch):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    _warn(client, owner)
    monkeypatch.setattr(get_settings(), "plans_enforced", False)
    assert _run(client, owner).mode == "off"
    assert _exists(client, pets)


def test_dry_run_counts_and_deletes_nothing(client, plans_on, deletion, sent):
    owner = _owner(client)
    _, banks, pets = _setup(client, owner)
    _warn(client, owner)
    deletion("dry_run")
    result = _run(client, owner)
    assert (result.mode, result.due, result.records, result.deleted_accounts) == (
        "dry_run", 1, 2, 0)
    assert _exists(client, pets) and _exists(client, banks[3])
    events = _db(client).scalars(
        select(AuditEvent).where(AuditEvent.type == "plan.deletion_dry_run")).all()
    assert len(events) == 1 and events[0].detail["records"] == 2


def test_after_grace_what_is_outside_is_deleted(client, plans_on, deletion, sent):
    owner = _owner(client)
    fam = _family(client, owner)
    banks = [_record(client, owner, fam, "bank") for _ in range(4)]
    pets = _record(client, owner, fam, "pets")
    # A member's record (the 5th Bank one, outside Free); Pets is shared.
    member = make_user(client, "member@example.com")
    friend = make_user(client, "friend@example.com")
    assert _person(client, owner, fam, "member@example.com", "family").status_code == 201
    r = client.post("/api/v1/records", json={"family_id": fam, "category": "bank"},
                    headers=member["headers"])
    assert r.status_code == 201, r.text
    theirs = r.json()["id"]
    _end_trial(client, owner)
    db = _db(client)
    db.add(ShareGrant(record_id=pets, recipient_user_id=friend["id"], field_scope=[],
                      status="active"))
    db.commit()
    assert client.put("/api/v1/plan/keep", json={"records": [banks[3]]},
                      headers=owner["headers"]).status_code == 200

    _warn(client, owner)
    sent.clear()
    result = _run(client, owner)
    assert (result.deleted_accounts, result.records) == (1, 3)
    # The choice was followed: banks[3] kept, banks[2] (newest unchosen) gone.
    assert [_exists(client, b) for b in banks] == [True, True, False, True]
    assert not _exists(client, pets) and not _exists(client, theirs)
    assert _db(client).scalars(select(ShareGrant)).all() == []

    row = _db(client).get(AccountPlan, owner["id"])
    assert (row.state, row.grace_ends_at, row.grace_from_plan) == ("ended", None, None)
    assert _db(client).scalars(select(PlanKeepChoice)).all() == []
    event = _db(client).scalars(
        select(AuditEvent).where(AuditEvent.type == "plan.deleted")).one()
    assert event.detail == {"records": 3, "categories": 2, "files": 0}
    assert any("permanently deleted today" in text for _, text in sent)
    # Running again does nothing more.
    again = plan_deletion.run(_db(client), at=datetime.now(timezone.utc) + timedelta(days=40))
    assert (again.due, again.deleted_accounts) == (0, 0)
    assert [_exists(client, b) for b in banks] == [True, True, False, True]


def test_files_over_storage_go_and_kept_records_stay(client, plans_on, deletion, sent):
    owner = _owner(client)
    fam = _family(client, owner)
    bank = _record(client, owner, fam, "bank")
    f = _upload(client, owner, bank, size=100).json()["id"]
    _end_trial(client, owner)  # Free has no storage: the file goes, the record stays
    db = _db(client)
    db.add(ShareGrant(record_id=bank, recipient_user_id=owner["id"], field_scope=[],
                      attachment_scope=[f], status="active"))
    db.commit()
    _warn(client, owner)
    result = _run(client, owner)
    assert (result.records, result.files) == (0, 1)
    assert _exists(client, bank)
    assert _db(client).get(RecordAttachment, f) is None
    assert _db(client).scalars(select(ShareGrant)).one().attachment_scope == []


def test_not_before_the_deletion_date(client, plans_on, deletion, sent):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    _warn(client, owner)
    result = plan_deletion.run(_db(client),
                               at=_deletion_date(client, owner) - timedelta(hours=1))
    assert result.due == 0 and _exists(client, pets)


def test_not_without_the_final_reminder_a_day_before(client, plans_on, deletion, sent):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    # The job was down: no reminder went out.
    result = _run(client, owner)
    assert result.skipped == {"final_warning_not_sent": 1} and _exists(client, pets)
    # It goes out late (on the deletion date); deletion waits another day.
    deletion_at = _deletion_date(client, owner)
    plans.send_grace_notices(_db(client), at=deletion_at + timedelta(hours=1))
    result = plan_deletion.run(_db(client), at=deletion_at + timedelta(hours=2))
    assert result.skipped == {"final_warning_not_sent": 1} and _exists(client, pets)
    result = plan_deletion.run(_db(client), at=deletion_at + timedelta(hours=22))
    assert result.deleted_accounts == 1 and not _exists(client, pets)


def test_subscribing_during_grace_means_no_deletion(client, plans_on, deletion, sent):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    _warn(client, owner)
    deletion_at = _deletion_date(client, owner)
    db = _db(client)
    user = db.get(User, owner["id"])
    row = plans.account_plan(db, user)
    row.plan, row.state, row.source = "premium", "active", "granted"
    row.ends_at = deletion_at + timedelta(days=365)
    plans.update_grace(db, user, row, from_plan="free")
    db.commit()
    result = plan_deletion.run(_db(client), at=deletion_at + timedelta(days=1))
    assert result.due == 0 and _exists(client, pets)


def test_play_accounts_wait_for_a_final_state(client, plans_on, deletion, sent):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    _warn(client, owner)
    db = _db(client)
    row = db.get(AccountPlan, owner["id"])
    row.source = "play"
    purchase = PlayPurchase(token_hash="a" * 64, user_id=owner["id"],
                            product_id="tijori_premium", state="SUBSCRIPTION_STATE_ON_HOLD",
                            expires_at=datetime.now(timezone.utc) - timedelta(days=40))
    db.add(purchase)
    db.commit()
    result = _run(client, owner)
    assert result.skipped == {"play_not_final": 1} and _exists(client, pets)
    db = _db(client)
    db.get(PlayPurchase, purchase.id).state = "SUBSCRIPTION_STATE_EXPIRED"
    db.commit()
    assert _run(client, owner).deleted_accounts == 1
    assert not _exists(client, pets)


def test_stop_switch_share_of_accounts(client, plans_on, deletion, sent, monkeypatch):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    _owner(client, "calm@example.com")
    client.get("/api/v1/plan", headers=_owner(client, "calm2@example.com")["headers"])
    _warn(client, owner)
    monkeypatch.setattr(get_settings(), "plan_deletion_max_share", 0.05)
    result = _run(client, owner)
    assert result.stopped and result.deleted_accounts == 0 and _exists(client, pets)
    assert _db(client).scalars(
        select(AuditEvent).where(AuditEvent.type == "plan.deletion_stopped")).one()


def test_stop_switch_number_of_records(client, plans_on, deletion, sent, monkeypatch):
    owner = _owner(client)
    _, _, pets = _setup(client, owner)
    _warn(client, owner)
    monkeypatch.setattr(get_settings(), "plan_deletion_max_records", 1)
    result = _run(client, owner)
    assert result.stopped and _exists(client, pets)


def test_one_failing_account_does_not_stop_the_rest(client, plans_on, deletion, sent,
                                                     monkeypatch):
    a = _owner(client, "a@example.com")
    b = _owner(client, "b@example.com")
    _, _, pets_a = _setup(client, a)
    _, _, pets_b = _setup(client, b)
    _warn(client, a)
    _warn(client, b)
    real = plan_deletion._delete

    def flaky(db, d, now):
        if d.user.id == a["id"]:
            raise RuntimeError("boom")
        return real(db, d, now)

    monkeypatch.setattr(plan_deletion, "_delete", flaky)
    result = _run(client, b)
    assert result.skipped == {"error": 1} and result.deleted_accounts == 1
    assert _exists(client, pets_a) and not _exists(client, pets_b)
