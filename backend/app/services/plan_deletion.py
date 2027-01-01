"""The deletion job (ADR-018 phase 3b): after the grace period, delete what is
still outside an account's plan.

HIGH RISK: Tijori can't read or restore vault data, so a deletion can never
be undone. Run daily by ``python -m app.cli plan-upkeep``. Safeguards, all
checked on every run:

- ``TIJORI_PLAN_DELETION`` is ``off`` unless set to ``dry_run`` (count and
  log only) or ``on``. Plans must also be enforced.
- An account is due only when its deletion date has passed, the plan is
  checked again just before deleting, and the final reminder went out at
  least ``FINAL_WARNING_LEAD`` before the run.
- Play accounts are skipped unless every one of their subscriptions is in a
  final state (expired, cancelled before payment, or replaced), as Google
  last reported it. The server keeps only fingerprints of purchase tokens,
  so it can't ask Google itself; renewals and restores reach it through
  Google's notifications and the app, and end the grace period.
- Stop switch: if the run would affect more than
  ``plan_deletion_max_share`` of accounts with a plan, or more than
  ``plan_deletion_max_records`` records, it deletes nothing and logs an
  alert.
- One account per transaction; audit entries and notices carry counts only.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass, field
from datetime import datetime, timedelta

from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import (
    AccountPlan,
    ApplePurchase,
    PlayPurchase,
    RecordAttachment,
    ShareGrant,
    User,
)
from app.services import plans
from app.services.audit import record_event

log = logging.getLogger("tijori.plan_deletion")

MODES = ("off", "dry_run", "on")
# The final reminder must have gone out at least this long before deleting.
FINAL_WARNING_LEAD = timedelta(hours=20)
# Play subscription states that can't come back by themselves.
PLAY_FINAL = {
    "SUBSCRIPTION_STATE_EXPIRED",
    "SUBSCRIPTION_STATE_PENDING_PURCHASE_CANCELED",
    "replaced",
}


def mode() -> str:
    value = get_settings().plan_deletion.strip().lower()
    return value if value in MODES else "off"


@dataclass
class Due:
    user: User
    row: AccountPlan
    outside: plans.Outside


@dataclass
class RunResult:
    mode: str
    due: int = 0
    deleted_accounts: int = 0
    records: int = 0
    files: int = 0
    stopped: bool = False
    skipped: dict[str, int] = field(default_factory=dict)

    def skip(self, reason: str) -> None:
        self.skipped[reason] = self.skipped.get(reason, 0) + 1


def _play_settled(db: Session, user: User) -> bool:
    states = db.scalars(select(PlayPurchase.state).where(PlayPurchase.user_id == user.id)).all()
    return all(s in PLAY_FINAL for s in states)


def _apple_settled(db: Session, user: User) -> bool:
    """Every Apple subscription is expired, refunded or withdrawn (ADR-018
    phase 5): none can renew by itself any more."""
    from app.services.app_store import FINAL

    rows = db.scalars(select(ApplePurchase).where(ApplePurchase.user_id == user.id)).all()
    return all(r.revoked or r.state in FINAL for r in rows)


def _due(db: Session, now: datetime, result: RunResult) -> list[Due]:
    """Accounts whose grace has ended and that pass every check."""
    out: list[Due] = []
    rows = db.scalars(select(AccountPlan).where(AccountPlan.grace_ends_at.is_not(None))).all()
    for candidate in rows:
        user = db.get(User, candidate.user_id)
        if user is None or user.status != "active":
            result.skip("account_not_active")
            continue
        # Checked again now: an ended plan moves on; a purchase ends grace.
        row = plans.account_plan(db, user, at=now)
        deletion = plans._aware(row.grace_ends_at)
        if deletion is None:
            result.skip("grace_ended")
            continue
        if now < deletion:
            continue  # not yet due; not counted
        if row.source == "play" and not _play_settled(db, user):
            result.skip("play_not_final")
            continue
        if row.source == "apple" and not _apple_settled(db, user):
            result.skip("apple_not_final")
            continue
        warned = plans.final_warning_sent_at(db, user.id, deletion)
        if warned is None or now - warned < FINAL_WARNING_LEAD:
            result.skip("final_warning_not_sent")
            continue
        outside = plans.outside_plan(db, user, plans.limits_for(row))
        if outside.empty():
            result.skip("nothing_outside")
            continue
        out.append(Due(user, row, outside))
    return out


def _over_limits(db: Session, due: list[Due]) -> str | None:
    settings = get_settings()
    accounts = db.scalar(select(func.count()).select_from(AccountPlan)) or 0
    records = sum(len(d.outside.records) for d in due)
    if accounts and len(due) / accounts > settings.plan_deletion_max_share:
        return f"{len(due)} of {accounts} accounts"
    if records > settings.plan_deletion_max_records:
        return f"{records} records"
    return None


def _delete(db: Session, d: Due, now: datetime) -> tuple[int, int]:
    """Delete one account's records and files outside its plan, end the
    grace period. The caller commits."""
    from app.services.account_deletion import delete_records
    from app.services.attachment_shares import drop_wraps_for_attachments

    gone = set(d.outside.records)
    files = db.execute(
        select(RecordAttachment.id, RecordAttachment.record_id)
        .where(RecordAttachment.id.in_(d.outside.files))
    ).all() if d.outside.files else []
    # Files over the storage limit on records that stay.
    lone = {fid: rid for fid, rid in files if rid not in gone}
    if lone:
        drop_wraps_for_attachments(db, list(lone))
        for grant in db.scalars(select(ShareGrant).where(
                ShareGrant.record_id.in_(set(lone.values())))).all():
            if any(f in lone for f in (grant.attachment_scope or [])):
                grant.attachment_scope = [f for f in grant.attachment_scope if f not in lone]
        from app.services.stream_files import queue_attachment_chunks

        queue_attachment_chunks(db, list(lone))
        db.execute(delete(RecordAttachment).where(RecordAttachment.id.in_(list(lone))))
    delete_records(db, list(gone))

    row = d.row
    row.grace_ends_at, row.grace_from_plan = None, None
    if row.state == "grace":
        row.state = "ended"
    row.updated_at = now
    plans._clear_choices(db, d.user.id)
    db.flush()
    return len(gone), len(files)


def run(db: Session, *, at: datetime | None = None) -> RunResult:
    """One daily run. Safe to repeat: a deleted account has no grace left."""
    current = mode()
    result = RunResult(mode=current)
    if current == "off" or not plans.enforced():
        result.mode = "off"
        return result
    now = at or plans._now()
    due = _due(db, now, result)
    db.commit()  # plan moves made by the checks above
    result.due = len(due)
    if not due:
        return result

    too_many = _over_limits(db, due)
    if too_many:
        result.stopped = True
        log.error("plan deletion stopped: the run would affect %s; nothing deleted", too_many)
        record_event(db, None, "plan.deletion_stopped", {
            "accounts": len(due), "records": sum(len(d.outside.records) for d in due),
            "mode": current,
        })
        return result

    for d in due:
        counts = {"user_id": d.user.id, "records": len(d.outside.records),
                  "categories": len(d.outside.categories), "files": len(d.outside.files)}
        if current == "dry_run":
            record_event(db, None, "plan.deletion_dry_run", counts)
            result.records += counts["records"]
            result.files += counts["files"]
            continue
        try:
            records, files = _delete(db, d, now)
            db.commit()
        except Exception:  # noqa: BLE001 - one account must not stop the rest
            db.rollback()
            log.exception("plan deletion failed for one account; skipped")
            result.skip("error")
            continue
        record_event(db, d.user.id, "plan.deleted", {
            "records": records, "categories": counts["categories"], "files": files,
        })
        result.deleted_accounts += 1
        result.records += records
        result.files += files
        plans._tell(db, d.user, "Records outside your Tijori plan were deleted",
                    deleted_text(records, counts["categories"], files))
    return result


def deleted_text(records: int, categories: int, files: int) -> str:
    what = plans._counts(records, categories, files, 0)
    return (f"As announced, {what} outside your Tijori plan "
            f"{'was' if records + files == 1 else 'were'} permanently deleted today. "
            "Everything your plan includes is still there.")
