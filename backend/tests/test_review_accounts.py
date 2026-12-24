"""App Store review accounts (ADR-024): a fixed signup code for exact
review emails only, nothing sent to them, and no reaching other people."""
from __future__ import annotations

import hashlib
import inspect
from datetime import timedelta

import pytest

from app.api import activities, auth, deliveries, emergency, families, partner_shares
from app.api import password_reset, sharing
from app.core.config import get_settings
from app.core.ratelimit import limiter
from app.models import AuditEvent
from app.services import review_accounts
from tests.conftest import make_user

CODE = "482913"
REVIEW = "appreview1@tijori.in"
SIGNUP = {
    "mobile": "98606 11156",
    "password": "correct horse battery",
    "display_name": "App Review",
}


@pytest.fixture(autouse=True)
def outbox(monkeypatch):
    """Capture codes instead of sending them."""
    sent: list[tuple[str, str, str]] = []
    monkeypatch.setattr(auth, "send_email_otp", lambda to, otp: sent.append(("email", to, otp)))
    monkeypatch.setattr(auth, "send_sms_otp", lambda to, otp: sent.append(("mobile", to, otp)))
    limiter.reset()
    yield sent
    limiter.reset()


@pytest.fixture
def review_on(monkeypatch):
    s = get_settings()
    monkeypatch.setattr(s, "review_emails", "AppReview1@tijori.in, appreview2@tijori.in")
    monkeypatch.setattr(s, "review_code_sha256", hashlib.sha256(CODE.encode()).hexdigest())
    tomorrow = review_accounts._today() + timedelta(days=1)
    monkeypatch.setattr(s, "review_accounts_until", tomorrow.isoformat())
    return s


def _start(client, email):
    return client.post("/api/v1/auth/signup/start", json={**SIGNUP, "email": email})


def _verify(client, sid, otp, channel="email"):
    return client.post(
        f"/api/v1/auth/signup/verify-{channel}", json={"signup_id": sid, "otp": otp}
    )


def _events(client, kind):
    from tests.conftest import engine  # noqa: PLC0415
    from sqlalchemy import select  # noqa: PLC0415
    from sqlalchemy.orm import Session  # noqa: PLC0415

    with Session(engine) as db:
        return db.scalars(select(AuditEvent).where(AuditEvent.type == kind)).all()


# --- signup ------------------------------------------------------------------


def test_review_email_signs_up_with_the_fixed_code_and_nothing_is_sent(
    client, outbox, review_on
):
    r = _start(client, "  AppReview1@Tijori.in ")
    assert r.status_code == 201, r.text
    body = r.json()
    assert body["email"] == REVIEW
    assert body["mobile"] is None  # email step only; the mobile is ignored
    assert outbox == []

    assert _verify(client, body["signup_id"], CODE).json()["email_verified"]
    done = client.post("/api/v1/auth/signup/complete", json={"signup_id": body["signup_id"]})
    assert done.status_code == 201, done.text
    assert done.json()["access_token"]
    assert outbox == []
    assert len(_events(client, "auth.signup.review_started")) == 1
    assert len(_events(client, "auth.signup.review_code_used")) == 1


def test_two_review_accounts_can_be_made(client, review_on):
    for email in (REVIEW, "appreview2@tijori.in"):
        sid = _start(client, email).json()["signup_id"]
        assert _verify(client, sid, CODE).status_code == 200
        done = client.post("/api/v1/auth/signup/complete", json={"signup_id": sid})
        assert done.status_code == 201, done.text


def test_a_wrong_code_is_refused_for_a_review_email(client, review_on):
    sid = _start(client, REVIEW).json()["signup_id"]
    assert _verify(client, sid, "000000").status_code == 400
    assert _verify(client, sid, CODE).status_code == 200


def test_a_normal_email_never_takes_the_fixed_code(client, outbox, review_on):
    r = _start(client, "someone@example.com")
    assert r.status_code == 201
    sid = r.json()["signup_id"]
    sent = {ch: otp for ch, _, otp in outbox}
    assert set(sent) == {"email", "mobile"}  # real codes go out as before
    if sent["email"] != CODE:
        assert _verify(client, sid, CODE).status_code == 400
    assert _verify(client, sid, sent["email"]).status_code == 200


@pytest.mark.parametrize(
    "email",
    [
        "appreview1+x@tijori.in",
        "app.review1@tijori.in",
        "appreview1@tijori.in.example.com",
        "appreview1@tijori.co",
        "xappreview1@tijori.in",
        "appreview3@tijori.in",
        "\u0430ppreview1@tijori.in",  # Cyrillic a
    ],
)
def test_look_alike_emails_get_real_codes(client, outbox, review_on, email):
    r = _start(client, email)
    if r.status_code == 422:
        return  # refused outright is fine too
    assert r.status_code == 201, r.text
    sent = {ch: otp for ch, _, otp in outbox}
    assert "email" in sent and "mobile" in sent
    if sent["email"] != CODE:
        assert _verify(client, r.json()["signup_id"], CODE).status_code == 400


def test_after_the_end_date_review_emails_are_normal(client, outbox, review_on, monkeypatch):
    yesterday = review_accounts._today() - timedelta(days=1)
    monkeypatch.setattr(review_on, "review_accounts_until", yesterday.isoformat())
    r = _start(client, REVIEW)
    assert r.status_code == 201
    assert r.json()["mobile"] == "+919860611156"
    sent = {ch: otp for ch, _, otp in outbox}
    assert set(sent) == {"email", "mobile"}
    if sent["email"] != CODE:
        assert _verify(client, r.json()["signup_id"], CODE).status_code == 400


def test_the_end_date_itself_still_works(client, review_on, monkeypatch):
    monkeypatch.setattr(review_on, "review_accounts_until", review_accounts._today().isoformat())
    sid = _start(client, REVIEW).json()["signup_id"]
    assert _verify(client, sid, CODE).status_code == 200


@pytest.mark.parametrize(
    "setting, value",
    [
        ("review_emails", ""),
        ("review_code_sha256", ""),
        ("review_code_sha256", "not-a-hash"),
        ("review_accounts_until", ""),
        ("review_accounts_until", "15/01/2027"),
    ],
)
def test_off_unless_every_setting_is_good(client, outbox, review_on, monkeypatch, setting, value):
    monkeypatch.setattr(review_on, setting, value)
    r = _start(client, REVIEW)
    assert r.status_code == 201
    sent = {ch: otp for ch, _, otp in outbox}
    assert set(sent) == {"email", "mobile"}
    if sent["email"] != CODE:
        assert _verify(client, r.json()["signup_id"], CODE).status_code == 400


def test_defaults_are_off():
    s = get_settings()
    assert s.review_emails == "" and s.review_code_sha256 == ""
    assert s.review_accounts_until == ""
    assert not review_accounts.code_accepted_for(REVIEW)


def test_resend_sends_nothing_to_a_review_email(client, outbox, review_on):
    sid = _start(client, REVIEW).json()["signup_id"]
    limiter.reset()
    r = client.post("/api/v1/auth/signup/resend", json={"signup_id": sid, "channel": "email"})
    assert r.status_code == 200, r.text
    assert outbox == []
    assert _verify(client, sid, CODE).status_code == 200


def test_fixed_code_tries_are_capped_across_signups(client, review_on):
    tries = 0
    while tries < review_accounts.MAX_TRIES_PER_DAY:
        sid = _start(client, REVIEW).json()["signup_id"]
        for _ in range(5):
            if tries == review_accounts.MAX_TRIES_PER_DAY:
                break
            assert _verify(client, sid, "000000").status_code == 400
            tries += 1
        # Restarting signup is the way round the per-signup limit.
        limiter._hits.pop("signup-ip:testclient", None)
        limiter._hits.pop(f"otp-email:{REVIEW}", None)
    sid = _start(client, REVIEW).json()["signup_id"]
    assert _verify(client, sid, CODE).status_code == 429  # even the right code


def test_password_reset_never_takes_the_fixed_code(client, review_on, monkeypatch):
    sid = _start(client, REVIEW).json()["signup_id"]
    _verify(client, sid, CODE)
    assert client.post(
        "/api/v1/auth/signup/complete", json={"signup_id": sid}
    ).status_code == 201
    sent: list[str] = []
    monkeypatch.setattr(password_reset, "send_email", lambda *a, **k: sent.append("email"))
    monkeypatch.setattr(password_reset, "send_email_otp", lambda *a, **k: sent.append("otp"),
                        raising=False)
    r = client.post("/api/v1/auth/password-reset/start", json={"email": REVIEW})
    assert r.status_code == 200, r.text
    done = client.post(
        "/api/v1/auth/password-reset/complete",
        json={
            "reset_id": r.json()["reset_id"],
            "email_code": CODE,
            "new_password": "a whole new password",
        },
    )
    assert done.status_code >= 400


# --- reaching other people ---------------------------------------------------

PAIR_CHECKED = [
    (sharing, "find_share_recipient"),
    (sharing, "create_share"),
    (families, "add_member"),
    (families, "request_confirmation"),
    (activities, "lookup_assignee"),
    (activities, "set_assignee"),
    (emergency, "create_rule"),
]
FIRMS_REFUSED = [
    (partner_shares, "create_share"),
    (deliveries, "decide_connection"),
]


@pytest.mark.parametrize("module, name", PAIR_CHECKED)
def test_every_way_to_reach_someone_checks_the_review_pair(module, name):
    assert "refuse_unless_review_pair(" in inspect.getsource(getattr(module, name))


@pytest.mark.parametrize("module, name", FIRMS_REFUSED)
def test_review_accounts_never_reach_partner_firms(module, name):
    assert "refuse_if_review_account(user)" in inspect.getsource(getattr(module, name))


def _calls(fid, email, user_id):
    return [
        ("post", f"/api/v1/families/{fid}/members", {"user_email": email}),
        ("post", "/api/v1/records/x/share-recipient", {"email": email}),
        ("post", "/api/v1/shares", {"record_id": "x", "recipient_email": email}),
        ("post", "/api/v1/shares", {"record_id": "x", "recipient_user_id": user_id}),
        ("post", "/api/v1/activities/x/assignee-lookup", {"email": email}),
        ("put", "/api/v1/activities/x/assignee", {"email": email}),
        # Firm routes are hidden while partner features are off in tests;
        # the source checks above cover them and confirm-request.
        ("post", "/api/v1/emergency/rules", {"record_id": "x", "recipient_user_id": user_id}),
    ]


def _family(client, h):
    fam = client.post("/api/v1/families", json={"name_meta": "Review"}, headers=h)
    assert fam.status_code in (200, 201), fam.text
    return fam.json()["id"]


def test_review_account_cannot_reach_real_people(client, review_on):
    me = make_user(client, REVIEW)
    other = make_user(client, "real.person@example.com")
    fid = _family(client, me["headers"])
    for method, url, body in _calls(fid, "real.person@example.com", other["id"]):
        r = getattr(client, method)(url, json=body, headers=me["headers"])
        assert r.status_code == 403, (url, body, r.status_code, r.text)
        assert r.json()["detail"] == review_accounts.REVIEW_ONLY


def test_unknown_emails_get_the_same_answer(client, review_on):
    """The refusal never tells whether a real email has an account."""
    me = make_user(client, REVIEW)
    make_user(client, "real.person@example.com")
    for email in ("real.person@example.com", "nobody@example.com"):
        r = client.post(
            "/api/v1/records/x/share-recipient", json={"email": email}, headers=me["headers"]
        )
        assert (r.status_code, r.json()["detail"]) == (403, review_accounts.REVIEW_ONLY)


def test_review_accounts_can_reach_each_other(client, review_on):
    me = make_user(client, REVIEW)
    other = make_user(client, "appreview2@tijori.in")
    fid = _family(client, me["headers"])
    for method, url, body in _calls(fid, "appreview2@tijori.in", other["id"]):
        r = getattr(client, method)(url, json=body, headers=me["headers"])
        # Past the review check: whatever comes next (unknown record, etc.).
        assert r.status_code != 403 or r.json().get("detail") not in (
            review_accounts.REVIEW_ONLY,
            review_accounts.REFUSED,
        ), (url, r.status_code, r.text)
    added = client.post(
        f"/api/v1/families/{fid}/members",
        json={"user_email": "appreview2@tijori.in"},
        headers=me["headers"],
    )
    assert added.status_code in (200, 201, 409), added.text


def test_review_account_stays_limited_after_the_end_date(client, review_on, monkeypatch):
    me = make_user(client, REVIEW)
    monkeypatch.setattr(review_on, "review_accounts_until", "2020-01-01")
    r = client.post(
        "/api/v1/activities/x/assignee-lookup",
        json={"email": "real.person@example.com"},
        headers=me["headers"],
    )
    assert r.status_code == 403


def test_real_users_can_still_reach_anyone_including_review_accounts(client, review_on):
    me = make_user(client, "real.person@example.com")
    make_user(client, REVIEW)
    fid = _family(client, me["headers"])
    for email in ("someone@example.com", REVIEW):
        for method, url, body in _calls(fid, email, "x"):
            r = getattr(client, method)(url, json=body, headers=me["headers"])
            assert r.status_code != 403 or r.json().get("detail") not in (
                review_accounts.REVIEW_ONLY,
                review_accounts.REFUSED,
            ), (url, r.status_code, r.text)
