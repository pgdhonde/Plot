"""App Store review accounts (ADR-024).

Apple's reviewer can't receive the codes we send at signup, and a new
device can't open an account made elsewhere (the keys never leave the
device that made them). So a short list of exact review emails can sign up
with one fixed code, on the reviewer's own device, which then makes its own
keys like any new account.

Limits:
- exact emails only (after the same trim + lowercase every signup gets);
- the code works only up to and including the end date (India time);
- off unless the emails, the code's hash and the end date are all set;
- signup only: unlocking a device, recovery and password reset never take it;
- review accounts reach only other review accounts (sharing, family,
  tasks, emergency access), and never partner firms.
"""

from __future__ import annotations

import hashlib
import hmac
import re
from datetime import date, datetime, timedelta, timezone

from fastapi import HTTPException

from app.core.config import get_settings
from app.core.ratelimit import limiter

MAX_TRIES_PER_DAY = 30
_INDIA = timezone(timedelta(hours=5, minutes=30))
_SHA256_HEX = re.compile(r"[0-9a-f]{64}")

REFUSED = (
    "This is an App Store review account. It can't share or connect with "
    "other people."
)
REVIEW_ONLY = (
    "Review accounts can share only with the review accounts given in the "
    "App Review notes."
)


def _today() -> date:
    return datetime.now(_INDIA).date()


def _listed_emails() -> frozenset[str]:
    """The emails in the setting, whatever the date or code."""
    raw = get_settings().review_emails
    return frozenset(e.strip().lower() for e in raw.split(",") if e.strip())


def _code_hash() -> str | None:
    value = get_settings().review_code_sha256.strip().lower()
    return value if _SHA256_HEX.fullmatch(value) else None


def _open_today() -> bool:
    raw = get_settings().review_accounts_until.strip()
    try:
        until = date.fromisoformat(raw)
    except ValueError:
        return False
    return _today() <= until


def code_accepted_for(email: str) -> bool:
    """Signup for this (already normalised) email uses the fixed code."""
    return (
        email in _listed_emails()
        and _code_hash() is not None
        and _open_today()
    )


def code_matches(email: str, otp: str) -> bool:
    expected = _code_hash()
    if expected is None or not code_accepted_for(email):
        return False
    # Restarting signup or "Resend code" resets the per-signup attempts, so
    # cap every try of the fixed code, right or wrong, across all review
    # emails: a reviewer needs a few; guessing six digits needs many more.
    limiter.hit("review-code-tries", MAX_TRIES_PER_DAY, window_seconds=86400)
    given = hashlib.sha256(otp.strip().encode("utf-8")).hexdigest()
    return hmac.compare_digest(given, expected)


def is_review_account(email: str) -> bool:
    """Listed, whatever the date: the account stays limited until deleted."""
    return email.strip().lower() in _listed_emails()


def refuse_if_review_account(user) -> None:
    """Partner firms: there's no review firm, so review accounts can't."""
    if is_review_account(user.email):
        raise HTTPException(status_code=403, detail=REFUSED)


def refuse_unless_review_pair(user, other_email: str | None) -> None:
    """A review account reaches only other review accounts (the reviewer
    makes two and shares between them). Checked on the email given, before
    anything is looked up, so it never tells whether a real email has an
    account. Real users are never affected."""
    if not is_review_account(user.email):
        return
    if other_email is None or not is_review_account(other_email):
        raise HTTPException(status_code=403, detail=REVIEW_ONLY)
