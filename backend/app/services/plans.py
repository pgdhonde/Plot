"""Plans and their limits (ADR-018).

Each family's limits come from its owner's plan, so a member adding records
to someone's family uses that family owner's plan. The server checks what it
can see without reading content: categories, record counts, file sizes,
families, people and links. Reminders and tags are inside encrypted data, so
their limits are checked by the app only.

While ``plans_enforced`` is off (or no launch date is set) every check
passes and nothing changes for anyone.
"""
from __future__ import annotations

import hashlib
import hmac
from dataclasses import dataclass, replace
from datetime import date, datetime, timedelta, timezone

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import (
    AccountPlan,
    PlayPurchase,
    FamilyContact,
    FamilyMember,
    Record,
    RecordAttachment,
    RecordLink,
    User,
)
from app.services.audit import record_event

MB = 1024 * 1024
PLAN_ORDER = ["free", "base", "premium", "super_premium"]
# How long past a Play subscription's expiry the plan stays, in case
# Google's renewal notification is late (the app also re-checks at start).
PLAY_NOTICE_SLACK = timedelta(days=3)
# Days before a plan ends that reminders go out.
REMINDER_DAYS = (7, 3, 1)


@dataclass(frozen=True)
class Plan:
    id: str
    name: str
    price_inr: int  # per year
    categories: frozenset[str]
    records_per_category: int | None  # None: no limit
    family_members: int
    families: int
    trusted_contacts: int
    storage_bytes: int
    reminders_per_category: int  # checked by the app only
    tags_per_category: int  # checked by the app only
    voice: bool
    search: bool
    link_categories: int | None  # categories a record may link into; None: no limit
    print_pdf: bool


# Each plan adds categories to the one below it. Hidden categories follow
# the one they belong with: Savings with Bank accounts, Medical history with
# Health records.
_FREE = {"bank", "savings", "insurance", "property"}
_BASE = _FREE | {"friends", "relatives", "investments", "utilities", "vault"}
_PREMIUM = _BASE | {
    "pets", "recipes", "health", "history", "career", "loans", "caution",
    "emergency", "ids", "wills", "education", "tax", "jewellery", "legal",
    "contacts",
}
_SUPER = _PREMIUM | {
    "collectibles", "companies", "traditions", "vehicles", "secrets", "digital",
    "crypto", "memories", "evidence", "providers",
}

PLANS: dict[str, Plan] = {
    "free": Plan("free", "Free", 0, frozenset(_FREE), 3, 2, 1, 3, 0, 0, 0,
                 False, False, 0, False),
    "base": Plan("base", "Base", 99, frozenset(_BASE), None, 4, 1, 3, 100 * MB, 3, 0,
                 False, False, 0, True),
    "premium": Plan("premium", "Premium", 999, frozenset(_PREMIUM), None, 6, 2, 10,
                    1024 * MB, 10, 5, True, True, 5, True),
    "super_premium": Plan("super_premium", "Super Premium", 4999, frozenset(_SUPER), None,
                          8, 4, 20, 2048 * MB, 20, 10, True, True, None, True),
}


def _trial_plan() -> Plan:
    """The trial: Premium, with Free's people limits and 300 MB."""
    return replace(PLANS["premium"], family_members=2, trusted_contacts=3,
                   storage_bytes=300 * MB)


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(value: datetime | None) -> datetime | None:
    if value is not None and value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value


def launch_day() -> datetime | None:
    raw = get_settings().plans_launched_on.strip()
    if not raw:
        return None
    try:
        d = date.fromisoformat(raw)
    except ValueError:
        return None
    return datetime(d.year, d.month, d.day, tzinfo=timezone.utc)


def enforced() -> bool:
    """Limits apply only when switched on and a launch day is set."""
    return get_settings().plans_enforced and launch_day() is not None


# =============================================================================
# The account's plan
# =============================================================================


def account_plan(db: Session, user: User, *, at: datetime | None = None) -> AccountPlan:
    """The account's plan row, created on first use. A trial or a paid plan
    that has passed its end becomes Free here (written to the audit log)."""
    now = at or _now()
    row = db.get(AccountPlan, user.id)
    if row is None:
        settings = get_settings()
        launch = launch_day()
        created = _aware(user.created_at) or now
        if launch is not None and created < launch:
            row = AccountPlan(
                user_id=user.id, plan="super_premium", state="active", source="granted",
                started_at=launch,
                ends_at=launch + timedelta(days=settings.granted_plan_days),
            )
        else:
            row = AccountPlan(
                user_id=user.id, plan="premium", state="trial", source="trial",
                started_at=created, ends_at=created + timedelta(days=settings.trial_days),
            )
        row.updated_at = now
        db.add(row)
        db.flush()
        record_event(db, user.id, "plan.start",
                     {"plan": row.plan, "state": row.state, "source": row.source})
    ends = _aware(row.ends_at)
    if ends is not None and row.source == "play":
        # A renewal Google hasn't told us about yet mustn't cut anyone off.
        ends += PLAY_NOTICE_SLACK
    if row.plan != "free" and ends is not None and now >= ends:
        previous = (row.plan, row.state)
        row.plan, row.state, row.ends_at = "free", "ended", None
        row.updated_at = now
        db.flush()
        record_event(db, user.id, "plan.end",
                     {"from_plan": previous[0], "from_state": previous[1]})
    return row


def limits_for(row: AccountPlan) -> Plan:
    if row.state == "trial":
        return _trial_plan()
    return PLANS.get(row.plan, PLANS["free"])


def family_owner(db: Session, family_id: str) -> User | None:
    owner_id = db.scalars(
        select(FamilyMember.user_id).where(
            FamilyMember.family_id == family_id, FamilyMember.role == "owner"
        )
    ).first()
    return db.get(User, owner_id) if owner_id else None


def family_limits(db: Session, family_id: str) -> tuple[User | None, Plan | None]:
    """The family owner and their limits; (None, None) when not enforced."""
    if not enforced():
        return None, None
    owner = family_owner(db, family_id)
    if owner is None:
        return None, None
    return owner, limits_for(account_plan(db, owner))


# =============================================================================
# Usage
# =============================================================================


def owned_family_ids(db: Session, user: User) -> list[str]:
    return list(db.scalars(
        select(FamilyMember.family_id).where(
            FamilyMember.user_id == user.id, FamilyMember.role == "owner"
        )
    ))


def storage_used(db: Session, user: User) -> int:
    families = owned_family_ids(db, user)
    if not families:
        return 0
    total = db.scalar(
        select(func.coalesce(func.sum(RecordAttachment.size_bytes), 0))
        .join(Record, Record.id == RecordAttachment.record_id)
        .where(Record.family_id.in_(families))
    )
    return int(total or 0)


def _people(db: Session, family_id: str, family: bool) -> int:
    relation = FamilyContact.relation == "family"
    return int(db.scalar(
        select(func.count(FamilyContact.id)).where(
            FamilyContact.family_id == family_id,
            relation if family else FamilyContact.relation != "family",
        )
    ) or 0)


def _category_count(db: Session, family_id: str, category: str) -> int:
    return int(db.scalar(
        select(func.count(Record.id)).where(
            Record.family_id == family_id, Record.category == category
        )
    ) or 0)


def usage(db: Session, user: User) -> dict:
    families = owned_family_ids(db, user)
    return {
        "families": len(families),
        "family_members": max((_people(db, f, True) for f in families), default=0),
        "trusted_contacts": max((_people(db, f, False) for f in families), default=0),
        "storage_bytes": storage_used(db, user),
        "records": int(db.scalar(
            select(func.count(Record.id)).where(Record.family_id.in_(families))
        ) or 0) if families else 0,
    }


# =============================================================================
# Checks (402 with a message the app shows on its upgrade sheet)
# =============================================================================


def _limit(message: str) -> HTTPException:
    return HTTPException(status_code=402, detail=message)


def _category_name(category: str) -> str:
    from app.services.categories import CATEGORIES

    for c in CATEGORIES:
        if c["id"] == category:
            return c["name"]
    return category


def _blocked_category(plan: Plan, category: str) -> HTTPException:
    return _limit(f"{_category_name(category)} isn't included in the {plan.name} plan. "
                  "Upgrade to add records here.")


def check_new_record(db: Session, family_id: str, category: str) -> None:
    _, plan = family_limits(db, family_id)
    if plan is None:
        return
    if category not in plan.categories:
        raise _blocked_category(plan, category)
    if plan.records_per_category is not None and (
        _category_count(db, family_id, category) >= plan.records_per_category
    ):
        raise _limit(f"The {plan.name} plan keeps up to {plan.records_per_category} "
                     f"records in {_category_name(category)}. Upgrade to add more.")


def record_is_writable(db: Session, rec: Record, plan: Plan | None = None) -> bool:
    """False when the record is outside the family owner's plan: its category
    isn't included, or it's past the per-category limit (the oldest records
    are the ones kept)."""
    if plan is None:
        _, plan = family_limits(db, rec.family_id)
        if plan is None:
            return True
    if rec.category not in plan.categories:
        return False
    if plan.records_per_category is None:
        return True
    kept = db.scalars(
        select(Record.id)
        .where(Record.family_id == rec.family_id, Record.category == rec.category)
        .order_by(Record.created_at, Record.id)
        .limit(plan.records_per_category)
    ).all()
    return rec.id in kept


def check_record_writable(db: Session, rec: Record) -> None:
    _, plan = family_limits(db, rec.family_id)
    if plan is None or record_is_writable(db, rec, plan):
        return
    raise _limit(f"This record is view-only on the {plan.name} plan. "
                 "Upgrade to change it.")


def check_upload(db: Session, rec: Record, size_bytes: int) -> None:
    owner, plan = family_limits(db, rec.family_id)
    if plan is None or owner is None:
        return
    if not record_is_writable(db, rec, plan):
        raise _limit(f"This record is view-only on the {plan.name} plan. "
                     "Upgrade to add files.")
    if plan.storage_bytes <= 0:
        raise _limit(f"The {plan.name} plan doesn't include document upload. "
                     "Upgrade to add files.")
    if storage_used(db, owner) + size_bytes > plan.storage_bytes:
        raise _limit(f"This file would go over the {plan.name} plan's "
                     f"{plan.storage_bytes // MB} MB of storage. Upgrade for more space.")


def check_new_family(db: Session, user: User) -> None:
    if not enforced():
        return
    plan = limits_for(account_plan(db, user))
    if len(owned_family_ids(db, user)) >= plan.families:
        word = "family" if plan.families == 1 else "families"
        raise _limit(f"The {plan.name} plan includes {plan.families} {word}. "
                     "Upgrade to create another.")


def check_new_person(db: Session, family_id: str, relation: str) -> None:
    _, plan = family_limits(db, family_id)
    if plan is None:
        return
    family = relation == "family"
    allowed = plan.family_members if family else plan.trusted_contacts
    if _people(db, family_id, family) >= allowed:
        what = "family members" if family else "trusted contacts"
        raise _limit(f"The {plan.name} plan includes {allowed} {what}. "
                     "Upgrade to add more.")


def check_new_link(db: Session, source: Record, target: Record) -> None:
    _, plan = family_limits(db, source.family_id)
    if plan is None:
        return
    if not record_is_writable(db, source, plan):
        raise _limit(f"This record is view-only on the {plan.name} plan. "
                     "Upgrade to change it.")
    if plan.link_categories is None:
        return
    if plan.link_categories <= 0:
        raise _limit(f"Linking records isn't included in the {plan.name} plan. "
                     "Upgrade to link related records.")
    linked = set(db.scalars(
        select(Record.category)
        .join(RecordLink, RecordLink.to_record == Record.id)
        .where(RecordLink.from_record == source.id)
    ))
    if target.category not in linked and len(linked) >= plan.link_categories:
        raise _limit(f"On the {plan.name} plan a record can link to records in up to "
                     f"{plan.link_categories} categories. Upgrade for unlimited links.")


# =============================================================================
# What the app shows
# =============================================================================


def plan_json(plan: Plan) -> dict:
    return {
        "id": plan.id,
        "name": plan.name,
        "price_inr": plan.price_inr,
        "categories": sorted(plan.categories),
        "records_per_category": plan.records_per_category,
        "family_members": plan.family_members,
        "families": plan.families,
        "trusted_contacts": plan.trusted_contacts,
        "storage_bytes": plan.storage_bytes,
        "reminders_per_category": plan.reminders_per_category,
        "tags_per_category": plan.tags_per_category,
        "voice": plan.voice,
        "search": plan.search,
        "link_categories": plan.link_categories,
        "print_pdf": plan.print_pdf,
    }


def summary(db: Session, user: User) -> dict:
    on = enforced()
    row = account_plan(db, user) if on else None
    purchase = _current_purchase(db, user) if row and row.source == "play" else None
    return {
        "enforced": on,
        "plan": row.plan if row else None,
        "state": row.state if row else None,
        "source": row.source if row else None,
        "ends_at": _aware(row.ends_at).isoformat() if row and row.ends_at else None,
        "limits": plan_json(limits_for(row)) if row else None,
        "usage": usage(db, user),
        "trial_days": get_settings().trial_days,
        # Play subscriptions (phase 2): the id the app sends with a purchase
        # so it can only count for this account, and whether it renews.
        "play_account_id": play_account_id(user),
        "play_product_id": purchase.product_id if purchase else None,
        "auto_renewing": purchase.auto_renewing if purchase else None,
        "catalogue": [plan_json(PLANS[p]) for p in PLAN_ORDER],
    }


# =============================================================================
# Google Play subscriptions (ADR-018 phase 2)
# =============================================================================


def play_account_id(user: User) -> str:
    """The id the app gives Google with a purchase (obfuscatedAccountId).
    Google returns it with the subscription, so a purchase can only ever
    count for the account that made it. Not the user id or email."""
    key = get_settings().jwt_secret.encode()
    return hmac.new(key, f"play-account:{user.id}".encode(), hashlib.sha256).hexdigest()


def token_hash(purchase_token: str) -> str:
    return hashlib.sha256(purchase_token.encode()).hexdigest()


def _parse_time(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def _entitled(p: PlayPurchase, now: datetime) -> bool:
    from app.services.google_play import ENTITLED

    expires = _aware(p.expires_at)
    return p.state in ENTITLED and expires is not None and now < expires + PLAY_NOTICE_SLACK


def _current_purchase(db: Session, user: User, now: datetime | None = None) -> PlayPurchase | None:
    """The best subscription this account has right now."""
    from app.services.google_play import PRODUCTS

    now = now or _now()
    live = [p for p in db.scalars(select(PlayPurchase).where(PlayPurchase.user_id == user.id))
            if _entitled(p, now) and p.product_id in PRODUCTS]
    if not live:
        return None
    return max(live, key=lambda p: (PLAN_ORDER.index(PRODUCTS[p.product_id]),
                                    _aware(p.expires_at)))


def record_play_subscription(db: Session, user: User, purchase_token: str, sub: dict) -> PlayPurchase:
    """Save what Google says about one subscription, then set the plan.
    The caller has already checked the subscription belongs to [user]."""
    line = (sub.get("lineItems") or [{}])[0]
    now = _now()
    h = token_hash(purchase_token)
    row = db.scalars(select(PlayPurchase).where(PlayPurchase.token_hash == h)).first()
    if row is None:
        row = PlayPurchase(token_hash=h, user_id=user.id, product_id=line.get("productId", ""),
                           state="", created_at=now)
        db.add(row)
    row.product_id = line.get("productId", row.product_id)
    row.state = sub.get("subscriptionState", "SUBSCRIPTION_STATE_UNSPECIFIED")
    row.expires_at = _parse_time(line.get("expiryTime"))
    row.auto_renewing = bool((line.get("autoRenewingPlan") or {}).get("autoRenewEnabled", False))
    row.updated_at = now
    # An upgrade or downgrade replaces the earlier subscription.
    linked = sub.get("linkedPurchaseToken")
    if linked:
        old = db.scalars(
            select(PlayPurchase).where(PlayPurchase.token_hash == token_hash(linked),
                                       PlayPurchase.user_id == user.id)
        ).first()
        if old is not None:
            old.state, old.updated_at = "replaced", now
    db.flush()
    apply_play_plan(db, user, now=now)
    return row


def apply_play_plan(db: Session, user: User, *, now: datetime | None = None) -> AccountPlan:
    """Set the plan from the account's Play subscriptions: the best one that
    is still running, or Free when the last one has ended."""
    from app.services.google_play import PRODUCTS

    now = now or _now()
    row = account_plan(db, user, at=now)
    best = _current_purchase(db, user, now)
    before = (row.plan, row.state, row.source)
    if best is not None:
        row.plan, row.state, row.source = PRODUCTS[best.product_id], "active", "play"
        row.ends_at = _aware(best.expires_at)
    elif row.source == "play" and row.plan != "free":
        # Expired, refunded or on hold: the plan ends now.
        row.plan, row.state, row.ends_at = "free", "ended", None
    if (row.plan, row.state, row.source) != before:
        row.updated_at = now
        db.flush()
        record_event(db, user.id, "plan.change", {
            "from_plan": before[0], "to_plan": row.plan, "state": row.state,
            "source": row.source,
        })
    return row


# =============================================================================
# Reminders before a plan ends (ADR-018 decision 4)
# =============================================================================


def at_risk(db: Session, user: User) -> dict:
    """What the Free plan wouldn't keep: counts and sizes only."""
    free = PLANS["free"]
    families = owned_family_ids(db, user)
    records = 0
    categories: set[str] = set()
    for family_id in families:
        rows = db.execute(
            select(Record.category, func.count(Record.id))
            .where(Record.family_id == family_id)
            .group_by(Record.category)
        ).all()
        for category, count in rows:
            keep = 0 if category not in free.categories else (free.records_per_category or count)
            extra = max(0, count - keep)
            if extra:
                records += extra
                categories.add(category)
    return {"records": records, "categories": len(categories),
            "storage_mb": round(storage_used(db, user) / MB)}


def reminder_text(plan_name: str, trial: bool, ends: datetime, risk: dict) -> str:
    what = "trial" if trial else "plan"
    when = f"{ends.day} {ends.strftime('%b')}"
    text = f"Your {plan_name} {what} ends on {when}. Subscribe in the app to keep everything."
    if risk["records"] or risk["storage_mb"]:
        parts = []
        if risk["records"]:
            parts.append(f"{risk['records']} records in {risk['categories']} categories")
        if risk["storage_mb"]:
            parts.append(f"{risk['storage_mb']} MB of documents")
        text += (f" Otherwise {' and '.join(parts)} become view-only for 30 days and are "
                 "then permanently deleted.")
    return text


def send_plan_reminders(db: Session, *, at: datetime | None = None) -> dict[str, int]:
    """Push and email reminders 7, 3 and 1 days before a trial, a granted
    plan, or a Play subscription that won't renew, ends. Once per day each."""
    from sqlalchemy.exc import IntegrityError

    from app.models import ReminderDispatch
    from app.services.notifications import DeliveryError, send_email
    from app.services.push import notify_user

    result = {"sent": 0, "skipped": 0}
    if not enforced():
        return result
    now = at or _now()
    for row in db.scalars(select(AccountPlan).where(AccountPlan.ends_at.is_not(None))).all():
        user = db.get(User, row.user_id)
        if user is None or user.status != "active":
            continue
        ends = _aware(row.ends_at)
        days = (ends.date() - now.date()).days
        if days not in REMINDER_DAYS:
            continue
        if row.source == "play":
            purchase = _current_purchase(db, user, now)
            if purchase is not None and purchase.auto_renewing:
                continue  # Google renews it
        db.add(ReminderDispatch(user_id=user.id, kind=f"plan_end_{days}",
                                sent_on=now.date().isoformat()))
        try:
            db.commit()
        except IntegrityError:
            db.rollback()
            result["skipped"] += 1
            continue
        text = reminder_text(limits_for(row).name, row.state == "trial", ends, at_risk(db, user))
        notify_user(db, user.id, "plan_ending", body=text)
        try:
            send_email(user.email, "Your Tijori plan ends soon",
                       f"{text}\n\nOpen the Tijori Android app and go to Account → Your plan.\n")
        except DeliveryError:
            pass  # the push went; tomorrow's reminder tries email again
        record_event(db, None, "plan.reminder", {"user_id": user.id, "days": days})
        result["sent"] += 1
    return result
