"""Consent ledger (ADR-015): fixed purposes and notices, save-first signup,
share events in the same transaction, hash chain, database guard, and
account deletion leaving the ledger alone."""
from __future__ import annotations

import pytest
from sqlalchemy import select, text
from sqlalchemy.exc import DBAPIError

from app.core.db import SessionLocal, engine
from app.models import ConsentLedger
from app.services import consent_ledger as ledger
from tests.conftest import make_user
from tests.test_sharing_by_email import _reset_limiter, _setup, _share  # noqa: F401
from tests.test_family_workflow import old_database  # noqa: F401
from tests.test_signup_verification import _start, _verify, outbox  # noqa: F401

PRIVACY = ("privacy-1.0", ledger.NOTICES["privacy_notice"]["privacy-1.0"])
HEADERS = {"X-Tijori-Channel": "android", "X-Tijori-App-Version": "0.1.0+12"}


def _consents(**overrides):
    version, h = PRIVACY
    base = {
        "privacy_notice": "granted",
        "age_18_plus": "granted",
        "marketing_email": "refused",
        **overrides,
    }
    return [
        {"purpose": p, "action": a, "notice_version": version, "notice_hash": h,
         "affirmative_action": "ticked_checkbox" if a == "granted" else "left_unticked"}
        for p, a in base.items()
    ]


def _rows(account_id=None):
    with SessionLocal() as db:
        q = select(ConsentLedger).order_by(ConsentLedger.seq)
        if account_id:
            q = q.where(ConsentLedger.user_id == account_id)
        return db.scalars(q).all()


def _verified_signup(client, outbox, email):  # noqa: F811
    sid = _start(client, email=email, mobile="98606 22" + str(len(email) % 10) + "56").json()[
        "signup_id"
    ]
    _verify(client, sid, "email", outbox["email"])
    _verify(client, sid, "mobile", outbox["mobile"])
    return sid


def test_signup_saves_consents_with_the_account(client, outbox):  # noqa: F811
    sid = _verified_signup(client, outbox, "ledger.one@example.com")
    r = client.post(
        "/api/v1/auth/signup/complete",
        json={"signup_id": sid, "consents": _consents()},
        headers=HEADERS,
    )
    assert r.status_code == 201, r.text
    rows = _rows()
    assert [(x.purpose, x.action) for x in rows] == [
        ("privacy_notice", "granted"), ("age_18_plus", "granted"),
        ("marketing_email", "refused"),
    ]
    first = rows[0]
    assert first.prev_hash == ledger.GENESIS
    assert first.notice_hash == PRIVACY[1]
    assert first.channel == "android" and first.app_version == "0.1.0+12"
    assert first.affirmative_action == "ticked_checkbox"
    assert first.subject_code == ledger.subject_code("ledger.one@example.com")
    with SessionLocal() as db:
        assert ledger.verify_chain(db) == (True, "")


def test_signup_without_required_consent_creates_no_account(client, outbox):  # noqa: F811
    sid = _verified_signup(client, outbox, "ledger.two@example.com")
    r = client.post(
        "/api/v1/auth/signup/complete",
        json={"signup_id": sid, "consents": _consents(age_18_plus="refused")},
    )
    assert r.status_code == 422
    assert _rows() == []
    # A wrong notice fingerprint: nothing saved either.
    bad = _consents()
    bad[0]["notice_hash"] = "0" * 64
    r = client.post("/api/v1/auth/signup/complete", json={"signup_id": sid, "consents": bad})
    assert r.status_code == 422
    assert _rows() == []
    # Still possible afterwards with the right choices.
    r = client.post(
        "/api/v1/auth/signup/complete", json={"signup_id": sid, "consents": _consents()}
    )
    assert r.status_code == 201


def test_unknown_purpose_version_or_action_refused(client):
    u = make_user(client, "ledger.three@example.com")
    for body in (
        {"purpose": "readiness_score", "action": "granted", "notice_version": "privacy-1.0"},
        {"purpose": "marketing_email", "action": "granted", "notice_version": "privacy-9.0"},
        {"purpose": "marketing_email", "action": "superseded", "notice_version": "privacy-1.0"},
        {"purpose": "sharing_grant", "action": "granted", "notice_version": "share-review-1.0"},
    ):
        assert client.post("/api/v1/consent", json=body, headers=u["headers"]).status_code == 422
    # The Privacy Notice can't be withdrawn here (only by deleting the account).
    r = client.post(
        "/api/v1/consent",
        json={"purpose": "privacy_notice", "action": "withdrawn", "notice_version": "privacy-1.0"},
        headers=u["headers"],
    )
    assert r.status_code == 422


def test_marketing_withdrawal_is_a_new_row_that_supersedes(client):
    u = make_user(client, "ledger.four@example.com")
    version, h = PRIVACY
    body = {"purpose": "marketing_email", "notice_version": version, "notice_hash": h,
            "affirmative_action": "tapped_toggle"}
    g = client.post("/api/v1/consent", json={**body, "action": "granted"}, headers=u["headers"])
    w = client.post("/api/v1/consent", json={**body, "action": "withdrawn"}, headers=u["headers"])
    assert g.status_code == w.status_code == 201
    rows = _rows(u["id"])
    assert [r.action for r in rows] == ["granted", "withdrawn"]
    assert rows[1].supersedes_event_id == rows[0].id
    status = client.get("/api/v1/consent/status", headers=u["headers"]).json()
    marketing = next(s for s in status if s["purpose_id"] == "marketing_email")
    assert marketing["action"] == "withdrawn" and marketing["user_can_withdraw"]
    history = client.get("/api/v1/consent", headers=u["headers"]).json()
    assert [e["action"] for e in history] == ["withdrawn", "granted"]


def test_older_builds_are_accepted_and_flagged(client):
    u = make_user(client, "ledger.five@example.com")
    r = client.post(
        "/api/v1/consent",
        json={"purpose": "marketing", "notice_version": "privacy-1.0", "action": "grant"},
        headers=u["headers"],
    )
    assert r.status_code == 201
    row = _rows(u["id"])[0]
    assert (row.purpose, row.action) == ("marketing_email", "granted")
    assert row.notice_hash == "" and row.channel == "unknown"
    assert row.affirmative_action == "not_recorded"


def test_share_and_revoke_are_recorded_with_the_share(client):
    owner, friend, rec = _setup(client)
    r = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"])
    assert r.status_code == 201
    grant_id = r.json()["id"]
    assert client.delete(f"/api/v1/shares/{grant_id}", headers=owner["headers"]).status_code == 200
    rows = [x for x in _rows(owner["id"]) if x.purpose == "sharing_grant"]
    assert [(x.action, x.affirmative_action) for x in rows] == [
        ("granted", "tapped_share"), ("withdrawn", "tapped_revoke"),
    ]
    assert rows[0].recipient_account_id == friend["id"]
    assert rows[0].recipient_code == ledger.subject_code("asha.kulkarni@example.com")
    assert rows[0].data_categories == ["insurance"]
    assert rows[0].notice_version == "share-review-1.0"
    assert rows[1].supersedes_event_id == rows[0].id
    assert rows[0].share_grant_id == grant_id
    history = client.get("/api/v1/consent", headers=owner["headers"]).json()
    assert history[0]["recipient"] == "asha.kulkarni@example.com"


def test_share_records_the_notice_the_app_showed(client):
    owner, friend, rec = _setup(client)
    r = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"],
               notice_version="share-review-1.1")
    assert r.status_code == 201, r.text
    row = [x for x in _rows(owner["id"]) if x.purpose == "sharing_grant"][0]
    assert row.notice_version == "share-review-1.1"
    assert row.notice_hash == ledger.NOTICES["share_review"]["share-review-1.1"]


def test_share_with_an_unknown_notice_is_refused_and_nothing_changes(client):
    owner, friend, rec = _setup(client)
    r = _share(client, owner, rec, "asha.kulkarni@example.com", ["Insurer"],
               notice_version="share-review-9.9")
    assert r.status_code == 422
    assert client.get(f"/api/v1/records/{rec}/shares", headers=owner["headers"]).json() == []
    assert not [x for x in _rows(owner["id"]) if x.purpose == "sharing_grant"]


def test_tampering_is_detected(client):
    u = make_user(client, "ledger.six@example.com")
    version, h = PRIVACY
    for action in ("granted", "withdrawn"):
        client.post(
            "/api/v1/consent",
            json={"purpose": "marketing_email", "notice_version": version, "notice_hash": h,
                  "action": action},
            headers=u["headers"],
        )
    with engine.begin() as conn:  # no guard installed in this test
        conn.execute(text("DROP TRIGGER IF EXISTS consent_ledger_guard ON consent_ledger"))
        conn.execute(text(
            "UPDATE consent_ledger SET action = 'granted' WHERE action = 'withdrawn'"
        ))
    with SessionLocal() as db:
        ok, problem = ledger.verify_chain(db)
    assert not ok and "changed" in problem


def test_database_refuses_edits_and_deletes(client):
    u = make_user(client, "ledger.seven@example.com")
    client.post(
        "/api/v1/consent",
        json={"purpose": "marketing_email", "notice_version": "privacy-1.0",
              "action": "granted"},
        headers=u["headers"],
    )
    ledger.install_guard(engine)
    try:
        for sql in ("UPDATE consent_ledger SET action = 'refused'", "DELETE FROM consent_ledger"):
            with pytest.raises(DBAPIError, match="cannot be changed or deleted"):
                with engine.begin() as conn:
                    conn.execute(text(sql))
        assert len(_rows(u["id"])) == 1
    finally:
        with engine.begin() as conn:
            conn.execute(text("DROP TRIGGER IF EXISTS consent_ledger_guard ON consent_ledger"))


def test_account_deletion_leaves_the_ledger(client):
    u = make_user(client, "ledger.eight@example.com")
    client.post(
        "/api/v1/consent",
        json={"purpose": "marketing_email", "notice_version": "privacy-1.0",
              "action": "granted"},
        headers=u["headers"],
    )
    ledger.install_guard(engine)
    try:
        r = client.post(
            "/api/v1/me/delete-account",
            json={"password": "password123", "confirm": "DELETE"}, headers=u["headers"],
        )
        assert r.status_code == 200, r.text
        rows = _rows(u["id"])
        assert len(rows) == 1 and rows[0].user_id == u["id"]
        with SessionLocal() as db:
            assert ledger.verify_chain(db)[0]
    finally:
        with engine.begin() as conn:
            conn.execute(text("DROP TRIGGER IF EXISTS consent_ledger_guard ON consent_ledger"))


def test_outdated_accounts(client, monkeypatch):
    a = make_user(client, "ledger.nine@example.com")
    b = make_user(client, "ledger.ten@example.com")
    for u in (a, b):
        client.post(
            "/api/v1/consent",
            json={"purpose": "privacy_notice", "notice_version": "privacy-1.0",
                  "action": "granted"},
            headers=u["headers"],
        )
    with SessionLocal() as db:
        assert ledger.outdated_accounts(db) == []
    monkeypatch.setitem(ledger.CURRENT_NOTICE, "privacy_notice", "privacy-2.0")
    with SessionLocal() as db:
        assert ledger.outdated_accounts(db) == sorted([a["id"], b["id"]])


def test_the_policy_with_plans_becomes_current_when_plans_go_on(client, monkeypatch):
    from app.core.config import get_settings

    u = make_user(client, "ledger.plans@example.com")
    client.post("/api/v1/consent", headers=u["headers"], json={
        "purpose": "privacy_notice", "notice_version": "privacy-1.0", "action": "granted"})

    def privacy_status():
        rows = client.get("/api/v1/consent/status", headers=u["headers"]).json()
        return next(r for r in rows if r["purpose_id"] == "privacy_notice")

    # Plans off (today's production): 1.0 stays current, nobody is asked.
    assert privacy_status()["current_version"] == "privacy-1.0"
    with SessionLocal() as db:
        assert ledger.outdated_accounts(db) == []

    settings = get_settings()
    monkeypatch.setattr(settings, "partner_api", "off")
    monkeypatch.setattr(settings, "plans_enforced", True)
    monkeypatch.setattr(settings, "plans_launched_on", "2020-01-01")
    assert privacy_status()["current_version"] == "privacy-1.1"
    with SessionLocal() as db:
        assert ledger.outdated_accounts(db) == [u["id"]]
    # Agreeing to 1.1 (the new app) clears it; old builds can still send 1.0.
    r = client.post("/api/v1/consent", headers=u["headers"], json={
        "purpose": "privacy_notice", "notice_version": "privacy-1.1", "action": "granted"})
    assert r.status_code == 201, r.text
    with SessionLocal() as db:
        assert ledger.outdated_accounts(db) == []


def test_the_policy_with_partners_becomes_current_when_partners_go_on(client, monkeypatch):
    from app.core.config import get_settings

    u = make_user(client, "ledger.partners@example.com")
    client.post("/api/v1/consent", headers=u["headers"], json={
        "purpose": "privacy_notice", "notice_version": "privacy-1.1", "action": "granted"})

    def privacy_status():
        rows = client.get("/api/v1/consent/status", headers=u["headers"]).json()
        return next(r for r in rows if r["purpose_id"] == "privacy_notice")

    settings = get_settings()
    monkeypatch.setattr(settings, "partner_api", "off")
    # Partners off: 1.2 and 1.3 aren't current, nobody is asked, but the
    # apps that send them are accepted already.
    assert privacy_status()["current_version"] not in ("privacy-1.2", "privacy-1.3")
    for version in ("privacy-1.2", "privacy-1.3"):
        r = client.post("/api/v1/consent", headers=u["headers"], json={
            "purpose": "privacy_notice", "notice_version": version, "action": "granted"})
        assert r.status_code == 201, r.text

    # Partners on: 1.3 (which adds sharing with a firm) is current, even with
    # plans on too.
    monkeypatch.setattr(settings, "plans_enforced", True)
    monkeypatch.setattr(settings, "plans_launched_on", "2020-01-01")
    monkeypatch.setattr(settings, "partner_api", "on")
    assert privacy_status()["current_version"] == "privacy-1.3"
    with SessionLocal() as db:
        assert ledger.outdated_accounts(db) == []
    # Someone still on 1.1 is asked again.
    v = make_user(client, "ledger.partners2@example.com")
    client.post("/api/v1/consent", headers=v["headers"], json={
        "purpose": "privacy_notice", "notice_version": "privacy-1.1", "action": "granted"})
    with SessionLocal() as db:
        assert v["id"] in ledger.outdated_accounts(db)


def test_the_policy_with_apple_becomes_current_when_apple_goes_on(client, monkeypatch):
    """ADR-018 phase 5: 1.4 adds buying plans on iPhone through Apple."""
    from app.core.config import get_settings

    u = make_user(client, "ledger.apple@example.com")

    def privacy_status():
        rows = client.get("/api/v1/consent/status", headers=u["headers"]).json()
        return next(r for r in rows if r["purpose_id"] == "privacy_notice")

    settings = get_settings()
    monkeypatch.setattr(settings, "apple_iap", "off")
    monkeypatch.setattr(settings, "partner_api", "on")
    # Apple off: 1.4 isn't current, but a new app that sends it (with its
    # exact fingerprint) is accepted already.
    assert privacy_status()["current_version"] == "privacy-1.3"
    r = client.post("/api/v1/consent", headers=u["headers"], json={
        "purpose": "privacy_notice", "notice_version": "privacy-1.4",
        "notice_hash": ledger.NOTICES["privacy_notice"]["privacy-1.4"], "action": "granted"})
    assert r.status_code == 201, r.text
    r = client.post("/api/v1/consent", headers=u["headers"], json={
        "purpose": "privacy_notice", "notice_version": "privacy-1.4",
        "notice_hash": ledger.NOTICES["privacy_notice"]["privacy-1.3"], "action": "granted"})
    assert r.status_code == 422

    # Apple on: 1.4 is current, whatever else is on.
    monkeypatch.setattr(settings, "apple_iap", "on")
    assert privacy_status()["current_version"] == "privacy-1.4"
    monkeypatch.setattr(settings, "partner_api", "off")
    assert privacy_status()["current_version"] == "privacy-1.4"
    with SessionLocal() as db:
        assert u["id"] not in ledger.outdated_accounts(db)


TRIAL = ("trial-notice-1.0", ledger.NOTICES["trial_notice"]["trial-notice-1.0"])


def test_signup_no_longer_needs_the_trial_notice_with_plans_on(
    client, outbox, monkeypatch  # noqa: F811
):
    """ADR-018 amendment (2026-12-23): the notice moved to the plan screen."""
    from app.core.config import get_settings

    monkeypatch.setattr(get_settings(), "plans_enforced", True)
    sid = _verified_signup(client, outbox, "ledger.trial1@example.com")
    r = client.post(
        "/api/v1/auth/signup/complete",
        json={"signup_id": sid, "consents": _consents()},
        headers=HEADERS,
    )
    assert r.status_code == 201, r.text
    assert "trial_notice" not in {x.purpose for x in _rows()}


def test_older_apps_can_still_send_the_trial_notice_at_signup(
    client, outbox, monkeypatch  # noqa: F811
):
    from app.core.config import get_settings

    monkeypatch.setattr(get_settings(), "plans_enforced", True)
    sid = _verified_signup(client, outbox, "ledger.trial2@example.com")
    consents = _consents() + [{
        "purpose": "trial_notice", "action": "granted", "notice_version": TRIAL[0],
        "notice_hash": TRIAL[1], "affirmative_action": "ticked_checkbox",
    }]
    r = client.post(
        "/api/v1/auth/signup/complete",
        json={"signup_id": sid, "consents": consents},
        headers=HEADERS,
    )
    assert r.status_code == 201, r.text
    assert ("trial_notice", "granted") in [(x.purpose, x.action) for x in _rows()]


def test_trial_notice_is_recorded_when_the_free_trial_is_chosen(client, monkeypatch):
    from app.core.config import get_settings

    monkeypatch.setattr(get_settings(), "plans_enforced", True)
    u = make_user(client, "ledger.trial3@example.com")

    def trial_status():
        rows = client.get("/api/v1/consent/status", headers=u["headers"]).json()
        return [r for r in rows if r["purpose_id"] == "trial_notice"]

    # Not yet acknowledged: nothing to show, and nobody is chased for it.
    assert trial_status() == []
    r = client.post("/api/v1/consent", headers=u["headers"], json={
        "purpose": "trial_notice", "notice_version": TRIAL[0], "notice_hash": TRIAL[1],
        "action": "granted", "affirmative_action": "tapped_button"})
    assert r.status_code == 201, r.text
    row = _rows(u["id"])[-1]
    assert (row.purpose, row.action, row.notice_hash) == ("trial_notice", "granted", TRIAL[1])
    assert row.affirmative_action == "tapped_button"
    assert trial_status() and trial_status()[0]["notice_version"] == TRIAL[0]
    # A wrong hash (different text shown) is refused.
    r = client.post("/api/v1/consent", headers=u["headers"], json={
        "purpose": "trial_notice", "notice_version": TRIAL[0], "notice_hash": "0" * 64,
        "action": "granted"})
    assert r.status_code == 422, r.text


def test_upgrade_chains_old_rows_and_drops_the_account_link(old_database):  # noqa: F811
    from sqlalchemy import inspect
    from sqlalchemy.orm import Session

    from app.core.db import Base
    from app.core.migrations import upgrade

    eng = old_database
    with eng.begin() as conn:
        conn.execute(text(
            "CREATE TABLE users (id VARCHAR PRIMARY KEY, email VARCHAR)"
        ))
        conn.execute(text(
            "CREATE TABLE consent_ledger (id VARCHAR PRIMARY KEY,"
            " user_id VARCHAR REFERENCES users(id), purpose VARCHAR,"
            " notice_version VARCHAR, action VARCHAR, at TIMESTAMP WITH TIME ZONE)"
        ))
        conn.execute(text("INSERT INTO users VALUES ('u1', 'Old@Example.com')"))
        conn.execute(text(
            "INSERT INTO consent_ledger VALUES"
            " ('c1', 'u1', 'privacy_notice', 'privacy-1.0', 'grant', now()),"
            " ('c2', 'u1', 'marketing', 'privacy-1.0', 'decline', now())"
        ))
    Base.metadata.create_all(bind=eng)
    added = upgrade(eng)
    assert "consent_ledger.chained" in added
    assert not inspect(eng).get_foreign_keys("consent_ledger")
    with Session(eng) as db:
        rows = db.scalars(select(ConsentLedger).order_by(ConsentLedger.seq)).all()
        assert [(r.purpose, r.action) for r in rows] == [
            ("privacy_notice", "granted"), ("marketing_email", "refused"),
        ]
        assert rows[0].subject_code == ledger.subject_code("old@example.com")
        assert ledger.verify_chain(db) == (True, "")
    # Protected from now on.
    with pytest.raises(DBAPIError):
        with eng.begin() as conn:
            conn.execute(text("DELETE FROM consent_ledger"))
