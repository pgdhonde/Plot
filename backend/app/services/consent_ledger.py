"""Consent ledger (ADR-015): one table, rows only ever added, hash-chained.

Each row is one consent event. The server checks the purpose, action and
notice (version and the fingerprint of its exact text) before writing.
Rows are chained in ``seq`` order: each stores the previous row's hash, and
its own hash covers its contents and that previous hash. A PostgreSQL
trigger (``install_guard``) refuses UPDATE, and DELETE except rows past the
legal retention period. Account deletion never touches the ledger.

Rows hold ids, purposes, notice versions and categories only, never record
contents or secrets.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import re
import uuid
from datetime import datetime, timezone

from fastapi import HTTPException, Request
from sqlalchemy import select, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import ConsentLedger

GENESIS = "0" * 64

# Notices: version -> SHA-256 of the exact text the app shows (hex). The
# privacy hash is of the app's Privacy Notice in a fixed form
# (privacyNoticeCanonical in mobile/lib/models/consent_models.dart); the
# share-review hash is of the text in the share sheet.
NOTICES: dict[str, dict[str, str]] = {
    "privacy_notice": {
        "privacy-1.0": "a9321d75aeb672332c6e6f7d79b2f1a6c452ee95ead1342946d213e174c6931b",
        # Adds Plans and payments (ADR-018).
        "privacy-1.1": "ba68c6ed0d3b3807c3894acfebcc1e7295042d97904c8c1e211444195f272843",
        # Adds Partners and your Tijori ID (ADR-017, ADR-022).
        "privacy-1.2": "6ac5c8faf3e14bcdb50083b866c9ac3b6f55ff00790ba13ebdc510b6464ffa95",
        # Adds Sharing with a firm (ADR-017 slice 3).
        "privacy-1.3": "30048fec2f43d5901ad170c217443908d9a9b14a6cf81e3058550e85afc513e0",
        # Adds buying plans on iPhone through Apple (ADR-018 phase 5).
        "privacy-1.4": "c3a4fb3156337c27559fa10f5ba338769d868d33c68e5739930245921e5c7f5a",
    },
    "share_review": {
        "share-review-1.0": "73031d6592f3ea612a01393bc0b134d0454085ca4c0e0f26323799e8f043158a",
        # Shorter text, also shown in the offer to share right after adding
        # a record; apps that show it say so with each share.
        "share-review-1.1": "3875e26562cd4c15c1ed8d7c0941739fa688e15539121ce4ad82d4565df6eed3",
    },
    # ADR-017: the text on the "Connect with this partner?" screen
    # (partnerConnectNotice in mobile/lib/models/partner_models.dart).
    "partner_connect": {
        "partner-connect-1.0": "eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead",
    },
    # ADR-017 slice 3: the review screen before sharing with a firm, with
    # "[firm]", "[Firm]", "[purpose]" and "[date]" where the app fills them in
    # (partnerShareNotice in mobile/lib/models/partner_models.dart).
    "partner_share": {
        "partner-share-1.0": "7350de16d9648ed0c7557c38637a88d6ef49eb5cec4516a5360c956245c813d2",
    },
    "terms": {},  # no Terms document yet
    # The trial notice (ADR-018; shown at "Continue with free trial" since
    # the 2026-12-23 amendment), with "[date]" where the app shows
    # the trial's end (trialNoticeCanonical in mobile/lib/models/plan_models.dart).
    "trial_notice": {
        "trial-notice-1.0": "e1757e6acc4cc63d25e96f44afa8c84ccd90bc5e26c3db6a2c2cc131656818b0",
    },
}
CURRENT_NOTICE = {
    "privacy_notice": "privacy-1.0",
    "share_review": "share-review-1.0",
    "trial_notice": "trial-notice-1.0",
    "partner_connect": "partner-connect-1.0",
    "partner_share": "partner-share-1.0",
}
# The Privacy Notice that describes plans becomes the current one when plans
# are switched on, so people aren't asked to agree to it before the app that
# shows it is out (launch order in ADR-018: app first, then plans on).
PRIVACY_WITH_PLANS = "privacy-1.1"
# The same for the Privacy Notice that describes partners and the Tijori ID:
# current only once the partner feature is on (TIJORI_PARTNER_API=on). It
# also covers plans, so it wins when both are on. 1.3 adds sharing with a
# firm (slice 3), which uses the same switch.
PRIVACY_WITH_PARTNERS = "privacy-1.3"
# The same for the Privacy Notice that describes buying plans on iPhone
# through Apple: current only once TIJORI_APPLE_IAP=on. It also covers
# partners and plans, so it wins over both.
PRIVACY_WITH_APPLE = "privacy-1.4"


def current_notice(notice: str) -> str | None:
    if notice == "privacy_notice":
        from app.services import app_store, plans

        if app_store.enabled():
            return PRIVACY_WITH_APPLE
        if get_settings().partner_api == "on":
            return PRIVACY_WITH_PARTNERS
        if plans.enforced():
            return PRIVACY_WITH_PLANS
    return CURRENT_NOTICE.get(notice)

# Purposes (version 1). user_can_withdraw: from "Your consents"; the
# Privacy Notice and 18+ are withdrawn only by deleting the account.
PURPOSES: dict[str, dict] = {
    "privacy_notice": dict(
        title="Privacy Notice", notice="privacy_notice", user_can_withdraw=False,
        categories=["account details", "encrypted vault content", "vault metadata",
                    "device keys"],
    ),
    "terms": dict(
        title="Terms & Conditions", notice="terms", user_can_withdraw=False,
        categories=["account details"],
    ),
    "age_18_plus": dict(
        title="I am 18 or older", notice="privacy_notice", user_can_withdraw=False,
        categories=["age confirmation"],
    ),
    "marketing_email": dict(
        title="Product news and offers by email", notice="privacy_notice",
        user_can_withdraw=True, categories=["email address", "name"],
    ),
    "trial_notice": dict(
        title="Free trial and plan limits", notice="trial_notice", user_can_withdraw=False,
        categories=["plan"],
    ),
    "sharing_grant": dict(
        title="Sharing a record", notice="share_review", user_can_withdraw=False,
        categories=[],  # the shared record's category, per event
    ),
    # ADR-017: accepting, declining, blocking or disconnecting a partner.
    # Withdrawn from Partners → Connections (Disconnect), not "Your consents".
    "partner_connection": dict(
        title="Connecting with a partner", notice="partner_connect", user_can_withdraw=False,
        categories=[],  # the partner's allowed categories, per event
    ),
    # ADR-017 slice 3: sharing items with a firm; withdrawn by revoking the
    # share in Partners.
    "partner_share": dict(
        title="Sharing with a partner", notice="partner_share", user_can_withdraw=False,
        categories=[],  # the share's category, per event
    ),
}
# Recorded by the app; sharing_grant and partner_connection are written by
# the server together with the change they record.
CLIENT_PURPOSES = {"privacy_notice", "terms", "age_18_plus", "marketing_email", "trial_notice"}
# Shown per share or per partner, not as one line in "Your consents".
_PER_RELATIONSHIP = {"sharing_grant", "partner_connection", "partner_share"}
REQUIRED_AT_SIGNUP = {"privacy_notice", "age_18_plus"}

ACTIONS = {"granted", "refused", "withdrawn", "superseded"}
AFFIRMATIVE = {
    "ticked_checkbox", "left_unticked", "tapped_button", "tapped_toggle",
    "tapped_share", "tapped_revoke", "not_recorded",
    # A share ended because the owner removed the recipient from the family.
    "member_removed",
}
CHANNELS = {"android", "ios", "web", "windows", "macos", "linux", "unknown"}

# App builds from before ADR-015.
_LEGACY_ACTIONS = {"grant": "granted", "decline": "refused", "withdraw": "withdrawn"}
_LEGACY_PURPOSES = {"marketing": "marketing_email"}

_APP_VERSION = re.compile(r"^[0-9A-Za-z.+\-]{1,32}$")
_LOCK_KEY = 15_015  # pg_advisory_xact_lock key for appending (ADR-015)


def subject_code(email: str) -> str:
    """One-way code for a person: HMAC-SHA256(secret, lower-cased email)."""
    key = get_settings().consent_subject_secret.encode()
    return hmac.new(key, email.strip().lower().encode(), hashlib.sha256).hexdigest()


def client_info(request: Request | None) -> tuple[str, str]:
    """(channel, app version) from the app's headers; unknown if absent."""
    if request is None:
        return "unknown", ""
    channel = (request.headers.get("x-tijori-channel") or "").strip().lower()
    version = (request.headers.get("x-tijori-app-version") or "").strip()
    return (
        channel if channel in CHANNELS else "unknown",
        version if _APP_VERSION.match(version) else "",
    )


def _event_hash(row: ConsentLedger) -> str:
    payload = json.dumps(
        {
            "event_id": row.id,
            "account_id": row.user_id,
            "subject_code": row.subject_code,
            "purpose_id": row.purpose,
            "action": row.action,
            "notice_version": row.notice_version,
            "notice_hash": row.notice_hash,
            "affirmative_action": row.affirmative_action,
            "data_categories": list(row.data_categories or []),
            "recipient_account_id": row.recipient_account_id,
            "recipient_code": row.recipient_code,
            "share_grant_id": row.share_grant_id,
            "channel": row.channel,
            "app_version": row.app_version,
            "supersedes_event_id": row.supersedes_event_id,
            "event_timestamp": row.at_iso,
            "prev_hash": row.prev_hash,
        },
        sort_keys=True,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode()).hexdigest()


def normalise(purpose: str, action: str) -> tuple[str, str]:
    """Accept the names older app builds send."""
    return _LEGACY_PURPOSES.get(purpose, purpose), _LEGACY_ACTIONS.get(action, action)


def check_notice(purpose: str, version: str, notice_hash: str | None) -> str:
    """The notice must be one the server knows, and the fingerprint (when
    sent) must match its exact text. Returns the hash to record ("" when an
    older build sent none)."""
    notice = PURPOSES[purpose]["notice"]
    known = NOTICES.get(notice, {})
    if version not in known:
        raise HTTPException(status_code=422, detail=f"unknown notice version for {purpose}")
    if notice_hash is None or notice_hash == "":
        return ""
    if not hmac.compare_digest(notice_hash.lower(), known[version]):
        raise HTTPException(
            status_code=422, detail="the notice text doesn't match this version"
        )
    return known[version]


def latest(
    db: Session, account_id: str, purpose: str, share_grant_id: str | None = None
) -> ConsentLedger | None:
    q = select(ConsentLedger).where(
        ConsentLedger.user_id == account_id, ConsentLedger.purpose == purpose
    )
    if share_grant_id is not None:
        q = q.where(ConsentLedger.share_grant_id == share_grant_id)
    return db.scalars(q.order_by(ConsentLedger.seq.desc())).first()


def append(
    db: Session,
    *,
    account_id: str,
    email: str,
    purpose: str,
    action: str,
    notice_version: str,
    notice_hash: str,
    affirmative_action: str,
    channel: str = "unknown",
    app_version: str = "",
    data_categories: list[str] | None = None,
    recipient_account_id: str | None = None,
    recipient_email: str | None = None,
    share_grant_id: str | None = None,
) -> ConsentLedger:
    """Add one event. Does not commit: the caller's transaction decides, so
    a share and its ledger row are saved together or not at all."""
    if purpose not in PURPOSES:
        raise HTTPException(status_code=422, detail="unknown purpose")
    if action not in ACTIONS:
        raise HTTPException(status_code=422, detail="unknown action")
    if affirmative_action not in AFFIRMATIVE:
        raise HTTPException(status_code=422, detail="unknown affirmative action")
    # One writer at a time, so the chain can't fork (released at commit).
    db.execute(text("SELECT pg_advisory_xact_lock(:k)"), {"k": _LOCK_KEY})
    tip = db.scalars(select(ConsentLedger).order_by(ConsentLedger.seq.desc())).first()
    before = latest(db, account_id, purpose, share_grant_id)
    now = datetime.now(timezone.utc)
    row = ConsentLedger(
        id=str(uuid.uuid4()),
        user_id=account_id,
        subject_code=subject_code(email),
        purpose=purpose,
        action=action,
        notice_version=notice_version,
        notice_hash=notice_hash,
        affirmative_action=affirmative_action,
        data_categories=list(data_categories or PURPOSES[purpose]["categories"]),
        recipient_account_id=recipient_account_id,
        recipient_code=subject_code(recipient_email) if recipient_email else None,
        share_grant_id=share_grant_id,
        channel=channel,
        app_version=app_version,
        supersedes_event_id=before.id if before else None,
        prev_hash=tip.event_hash if tip else GENESIS,
        at=now,
        at_iso=now.isoformat(),
    )
    row.event_hash = _event_hash(row)
    db.add(row)
    db.flush()
    return row


def share_event(
    db: Session,
    *,
    sharer_id: str,
    sharer_email: str,
    recipient_id: str,
    recipient_email: str | None,
    grant_id: str,
    category: str,
    action: str,
    affirmative_action: str,
    request: Request | None = None,
    notice_version: str | None = None,
) -> ConsentLedger:
    """A share (granted) or its end (withdrawn), written in the same
    transaction as the share change itself.

    notice_version: the share notice the app showed, when it says (a known
    version only: 422 otherwise). Apps that don't say showed share-review-1.0.
    """
    channel, app_version = client_info(request)
    version = notice_version or CURRENT_NOTICE["share_review"]
    if version not in NOTICES["share_review"]:
        raise HTTPException(status_code=422, detail="unknown share notice version")
    return append(
        db,
        account_id=sharer_id,
        email=sharer_email,
        purpose="sharing_grant",
        action=action,
        notice_version=version,
        notice_hash=NOTICES["share_review"][version],
        affirmative_action=affirmative_action,
        channel=channel,
        app_version=app_version,
        data_categories=[category],
        recipient_account_id=recipient_id,
        recipient_email=recipient_email,
        share_grant_id=grant_id,
    )


def partner_connection_event(
    db: Session,
    *,
    user_id: str,
    email: str,
    connection_id: str,
    categories: list[str],
    action: str,
    affirmative_action: str,
    notice_version: str,
    notice_hash: str | None,
    request: Request | None = None,
) -> ConsentLedger:
    """A customer's answer to a partner (ADR-017), written in the same
    transaction as the connection change. The connection id goes in
    ``share_grant_id`` (the ledger's per-relationship id)."""
    checked_hash = check_notice("partner_connection", notice_version, notice_hash)
    channel, app_version = client_info(request)
    return append(
        db,
        account_id=user_id,
        email=email,
        purpose="partner_connection",
        action=action,
        notice_version=notice_version,
        notice_hash=checked_hash,
        affirmative_action=affirmative_action,
        channel=channel,
        app_version=app_version,
        data_categories=list(categories) or ["none"],
        share_grant_id=connection_id,
    )


def partner_share_event(
    db: Session,
    *,
    user_id: str,
    email: str,
    share_id: str,
    category: str,
    action: str,
    affirmative_action: str,
    notice_version: str,
    notice_hash: str | None,
    request: Request | None = None,
) -> ConsentLedger:
    """A customer sharing items with a firm, or revoking that (ADR-017
    slice 3), written in the same transaction as the share change. The
    share id goes in ``share_grant_id``."""
    checked_hash = check_notice("partner_share", notice_version, notice_hash)
    channel, app_version = client_info(request)
    return append(
        db,
        account_id=user_id,
        email=email,
        purpose="partner_share",
        action=action,
        notice_version=notice_version,
        notice_hash=checked_hash,
        affirmative_action=affirmative_action,
        channel=channel,
        app_version=app_version,
        data_categories=[category],
        share_grant_id=share_id,
    )


def verify_chain(db: Session) -> tuple[bool, str]:
    """Walk the ledger in order. Returns (ok, what's wrong)."""
    rows = db.scalars(select(ConsentLedger).order_by(ConsentLedger.seq)).all()
    prev = None
    for i, row in enumerate(rows):
        if i == 0:
            # Rows past the retention period may have been purged.
            if row.prev_hash != GENESIS and get_settings().consent_retention_years <= 0:
                return False, f"first event {row.id} doesn't start the chain"
        elif row.prev_hash != prev:
            return False, f"event {row.id} doesn't follow the one before it"
        if row.event_hash != _event_hash(row):
            return False, f"event {row.id} was changed"
        prev = row.event_hash
    return True, ""


def status_for(db: Session, account_id: str) -> list[dict]:
    """Where each purpose (except sharing) stands for this account."""
    out = []
    for purpose, spec in PURPOSES.items():
        if purpose in _PER_RELATIONSHIP:
            continue
        current = current_notice(spec["notice"])
        if purpose == "terms" and current is None:
            continue  # no Terms document yet
        row = latest(db, account_id, purpose)
        if purpose == "trial_notice" and row is None:
            continue  # accounts from before plans never saw it
        out.append({
            "purpose_id": purpose,
            "title": spec["title"],
            "action": row.action if row else None,
            "notice_version": row.notice_version if row else None,
            "current_version": current,
            "event_timestamp": row.at_iso if row else None,
            "user_can_withdraw": spec["user_can_withdraw"],
        })
    return out


def outdated_accounts(db: Session) -> list[str]:
    """Account ids whose latest Privacy Notice consent is an older version."""
    current = current_notice("privacy_notice")
    rows = db.scalars(
        select(ConsentLedger)
        .where(ConsentLedger.purpose == "privacy_notice")
        .order_by(ConsentLedger.seq)
    ).all()
    last: dict[str, ConsentLedger] = {}
    for r in rows:
        last[r.user_id] = r
    return sorted(
        a for a, r in last.items() if r.action == "granted" and r.notice_version != current
    )


def purge_expired(db: Session) -> int:
    """Remove rows past the legal retention period (none while it is 0)."""
    years = get_settings().consent_retention_years
    if years <= 0:
        return 0
    res = db.execute(
        text("DELETE FROM consent_ledger WHERE at < now() - make_interval(years => :y)"),
        {"y": years},
    )
    db.commit()
    return res.rowcount or 0


# ---------------------------------------------------------------------------
# Database protection and the upgrade of rows from before ADR-015
# ---------------------------------------------------------------------------

def install_guard(engine: Engine) -> None:
    """The trigger that refuses UPDATE, and DELETE of rows younger than the
    retention period. Re-created at each start so it follows the setting."""
    years = int(get_settings().consent_retention_years)
    delete_rule = (
        f"OLD.at < now() - make_interval(years => {years})" if years > 0 else "false"
    )
    with engine.begin() as conn:
        conn.execute(text(f"""
            CREATE OR REPLACE FUNCTION consent_ledger_guard() RETURNS trigger AS $$
            BEGIN
              IF TG_OP = 'DELETE' AND {delete_rule} THEN
                RETURN OLD;
              END IF;
              RAISE EXCEPTION 'consent_ledger rows cannot be changed or deleted (ADR-015)';
            END;
            $$ LANGUAGE plpgsql
        """))
        conn.execute(text("DROP TRIGGER IF EXISTS consent_ledger_guard ON consent_ledger"))
        conn.execute(text(
            "CREATE TRIGGER consent_ledger_guard BEFORE UPDATE OR DELETE ON consent_ledger "
            "FOR EACH ROW EXECUTE FUNCTION consent_ledger_guard()"
        ))


def upgrade_old_rows(engine: Engine) -> int:
    """Rows written before ADR-015 (no hash): give them codes, the new
    names and a chain, in time order. Runs before the trigger exists."""
    with Session(engine) as db:
        old = db.scalars(
            select(ConsentLedger).where(ConsentLedger.event_hash == "").order_by(ConsentLedger.seq)
        ).all()
        if not old:
            return 0
        # Old rows are the whole ledger at this point (hashed rows only come
        # from this version), chained in seq order like every later row.
        prev = GENESIS
        for row in old:
            email = db.execute(
                text("SELECT email FROM users WHERE id = :id"), {"id": row.user_id}
            ).scalar()
            row.purpose, row.action = normalise(row.purpose, row.action)
            row.subject_code = subject_code(email) if email else ""
            row.affirmative_action = "not_recorded"
            row.channel = "unknown"
            row.data_categories = list(PURPOSES.get(row.purpose, {}).get("categories", []))
            at = row.at if row.at.tzinfo else row.at.replace(tzinfo=timezone.utc)
            row.at_iso = at.isoformat()
            row.prev_hash = prev
            row.event_hash = _event_hash(row)
            prev = row.event_hash
        db.commit()
        return len(old)
