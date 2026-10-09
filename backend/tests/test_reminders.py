"""Daily email summaries: counts only, idempotent per day, respects opt-out."""
from __future__ import annotations

from datetime import date

import pytest

from app.core.db import get_db
from app.services import reminders
from app.services.notifications import DeliveryError
from tests.conftest import make_user

SEALED = {"ciphertext": "c2VhbGVk", "nonce": "bm9uY2U=", "wrapped_dek": "a2V5"}
TODAY = date(2026, 10, 7)


@pytest.fixture
def outbox(monkeypatch):
    sent = []
    monkeypatch.setattr(
        reminders, "send_email", lambda to, subject, text: sent.append((to, subject, text))
    )
    return sent


def _db(client):
    return next(client.app.dependency_overrides[get_db]())


def _user_with_items(client, email, dues):
    u = make_user(client, email)
    fam = client.post(
        "/api/v1/families", json={"name_meta": "Dhonde"}, headers=u["headers"]
    ).json()["id"]
    rec = client.post(
        "/api/v1/records", json={"family_id": fam, "category": "insurance"}, headers=u["headers"]
    ).json()["id"]
    for due in dues:
        client.post(
            f"/api/v1/records/{rec}/activities",
            json={"kind": "Task", "due": due, "content": SEALED},
            headers=u["headers"],
        )
    return u


def test_summary_counts_only_and_once_per_day(client, outbox):
    _user_with_items(
        client,
        "rem@example.com",
        ["2026-10-01", "2026-10-07", "2026-10-09", "2026-12-01"],  # overdue, today, soon, later
    )
    result = reminders.send_daily_summaries(_db(client), TODAY)
    assert result["sent"] == 1
    to, subject, text = outbox[0]
    assert to == "rem@example.com"
    assert subject == "Tijori: 1 overdue, 1 due today, 1 due in the next 3 days"
    assert "c2VhbGVk" not in text

    # Re-running the same day sends nothing new.
    again = reminders.send_daily_summaries(_db(client), TODAY)
    assert again["sent"] == 0 and len(outbox) == 1


def test_nothing_due_means_no_email(client, outbox):
    _user_with_items(client, "quiet@example.com", ["2026-12-01"])
    assert reminders.send_daily_summaries(_db(client), TODAY)["sent"] == 0
    assert outbox == []


def test_opt_out_is_respected(client, outbox):
    u = _user_with_items(client, "optout@example.com", ["2026-10-01"])
    r = client.put(
        "/api/v1/me/notification-preferences", json={"email_summary": False}, headers=u["headers"]
    )
    assert r.json() == {"email_summary": False}
    assert client.get(
        "/api/v1/me/notification-preferences", headers=u["headers"]
    ).json() == {"email_summary": False}
    assert reminders.send_daily_summaries(_db(client), TODAY)["sent"] == 0


def test_failed_send_is_retried_next_run(client, monkeypatch):
    _user_with_items(client, "retry@example.com", ["2026-10-01"])

    def fail(*args):
        raise DeliveryError("email could not be sent")

    monkeypatch.setattr(reminders, "send_email", fail)
    assert reminders.send_daily_summaries(_db(client), TODAY)["failed"] == 1

    sent = []
    monkeypatch.setattr(reminders, "send_email", lambda *a: sent.append(a))
    assert reminders.send_daily_summaries(_db(client), TODAY)["sent"] == 1


def test_done_items_and_other_families_are_not_counted(client, outbox):
    owner = _user_with_items(client, "fam1@example.com", ["2026-10-01"])
    _user_with_items(client, "fam2@example.com", [])
    acts = client.get(
        f"/api/v1/families/{client.get('/api/v1/families', headers=owner['headers']).json()[0]['id']}/activities",
        headers=owner["headers"],
    ).json()
    client.patch(
        f"/api/v1/activities/{acts[0]['id']}", json={"status": "Done"}, headers=owner["headers"]
    )
    assert reminders.send_daily_summaries(_db(client), TODAY)["sent"] == 0


def test_test_email_sends_now_without_using_daily_slot(client, outbox, monkeypatch):
    from app.core.ratelimit import limiter

    limiter.reset()
    u = _user_with_items(client, "testmail@example.com", ["2026-10-01"])
    r = client.post("/api/v1/me/reminders/test-email", headers=u["headers"])
    assert r.status_code == 200, r.text
    assert r.json()["sent_to"] == "testmail@example.com"
    assert outbox[-1][1].startswith("[Test] Tijori: 1 overdue")

    # Today's real summary still goes out afterwards.
    assert reminders.send_daily_summaries(_db(client), date.today())["sent"] == 1
    limiter.reset()


def test_test_email_with_nothing_due(client, outbox):
    from app.core.ratelimit import limiter

    limiter.reset()
    u = _user_with_items(client, "quietmail@example.com", [])
    client.post("/api/v1/me/reminders/test-email", headers=u["headers"])
    assert outbox[-1][1] == "[Test] Tijori: nothing due in the next 3 days"
    limiter.reset()
