"""Daily reminder summaries by email (R13, R24).

Run once a day (or more often — it is idempotent per user per day):

    python -m app.cli send-reminders

For each user with open activities that are overdue or due within the next
three days, send one email with counts only. Activity titles and notes are
encrypted on the device, so the server could not include them even if it
wanted to — the email just says how many things need attention.

Phone notifications with the actual titles are scheduled on the device by
the app itself.
"""
from __future__ import annotations

from datetime import date, timedelta

from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.models import (
    Activity,
    FamilyMember,
    NotificationPreference,
    Record,
    ReminderDispatch,
    User,
)
from app.services.audit import record_event
from app.services.notifications import DeliveryError, send_email
from app.services.push import notify_user

SOON_DAYS = 3
KIND = "daily_summary"


def counts_for(db: Session, user: User, today: date) -> dict[str, int]:
    """Open activities on the user's own records, by urgency."""
    family_ids = select(FamilyMember.family_id).where(FamilyMember.user_id == user.id)
    soon = (today + timedelta(days=SOON_DAYS)).isoformat()
    dues = db.scalars(
        select(Activity.due)
        .join(Record, Record.id == Activity.record_id)
        .where(
            Record.family_id.in_(family_ids),
            Record.owner_user_id == user.id,
            Activity.status == "Open",
            Activity.due.is_not(None),
            Activity.due <= soon,  # ISO dates compare correctly as text
        )
    ).all()
    t = today.isoformat()
    return {
        "overdue": sum(1 for d in dues if d < t),
        "today": sum(1 for d in dues if d == t),
        "soon": sum(1 for d in dues if d > t),
    }


def _wants_email(db: Session, user: User) -> bool:
    pref = db.get(NotificationPreference, user.id)
    return pref is None or pref.email_summary


def _message(counts: dict[str, int]) -> tuple[str, str]:
    parts = []
    if counts["overdue"]:
        parts.append(f"{counts['overdue']} overdue")
    if counts["today"]:
        parts.append(f"{counts['today']} due today")
    if counts["soon"]:
        parts.append(f"{counts['soon']} due in the next {SOON_DAYS} days")
    summary = ", ".join(parts)
    subject = f"Tijori: {summary}"
    text = (
        f"You have {summary} in your family's Tijori.\n\n"
        "Open the Tijori app and go to Activity to see what they are.\n\n"
        "For your privacy, this email never includes what the items are — "
        "those details are encrypted and only visible in the app.\n\n"
        "To stop these emails, turn off \"Email summary\" in the app's "
        "notification settings.\n"
    )
    return subject, text


def send_daily_summaries(db: Session, today: date | None = None) -> dict[str, int]:
    """Send today's summaries. Returns how many were sent, skipped, failed."""
    today = today or date.today()
    result = {"sent": 0, "skipped": 0, "failed": 0}
    users = db.scalars(select(User).where(User.status == "active")).all()
    for user in users:
        if not _wants_email(db, user):
            result["skipped"] += 1
            continue
        counts = counts_for(db, user, today)
        if not any(counts.values()):
            result["skipped"] += 1
            continue

        # Claim today's slot first: a concurrent or repeated run fails here.
        db.add(ReminderDispatch(user_id=user.id, kind=KIND, sent_on=today.isoformat()))
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
            result["skipped"] += 1
            continue

        subject, text = _message(counts)
        try:
            send_email(user.email, subject, text)
        except DeliveryError:
            # Release the slot so the next run retries.
            dispatch = db.scalars(
                select(ReminderDispatch).where(
                    ReminderDispatch.user_id == user.id,
                    ReminderDispatch.kind == KIND,
                    ReminderDispatch.sent_on == today.isoformat(),
                )
            ).first()
            if dispatch is not None:
                db.delete(dispatch)
                db.commit()
            result["failed"] += 1
            continue

        record_event(db, None, "reminder.summary_sent", {"user_id": user.id, **counts})
        notify_user(db, user.id, "summary", body=subject)
        result["sent"] += 1
    return result


def send_test_summary(db: Session, user: User, today: date | None = None) -> dict[str, int]:
    """Send this user's summary now (doesn't use up today's daily email)."""
    today = today or date.today()
    counts = counts_for(db, user, today)
    if any(counts.values()):
        subject, text = _message(counts)
        subject = f"[Test] {subject}"
    else:
        subject = "[Test] Tijori: nothing due in the next 3 days"
        text = (
            "Nothing in your family's Tijori is overdue or due in the next "
            f"{SOON_DAYS} days.\n\nThis was a test of your daily email summary.\n"
        )
    send_email(user.email, subject, text)
    record_event(db, user.id, "reminder.test_sent", counts)
    return counts
