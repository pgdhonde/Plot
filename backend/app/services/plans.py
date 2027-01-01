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
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import (
    AccountPlan,
    ApplePurchase,
    FamilyContact,
    FamilyMember,
    PlanKeepChoice,
    PlayPurchase,
    Record,
    RecordAttachment,
    RecordLink,
    ShareGrant,
    User,
)
from app.services.audit import record_event

MB = 1024 * 1024
PLAN_ORDER = ["free", "base", "premium", "super_premium"]
# How long past a store subscription's expiry the plan stays, in case the
# renewal notification is late (the app also re-checks at start).
PLAY_NOTICE_SLACK = timedelta(days=3)
# Plans bought in a store: Google Play, or Apple (ADR-018 phase 5).
STORE_SOURCES = ("play", "apple")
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
    """In UTC, so day counts don't depend on the database's time zone."""
    if value is None:
        return None
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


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
    if ends is not None and row.source in STORE_SOURCES:
        # A renewal the store hasn't told us about yet mustn't cut anyone off.
        ends += PLAY_NOTICE_SLACK
    if row.plan != "free" and ends is not None and now >= ends:
        previous = (row.plan, row.state)
        row.plan, row.state, row.ends_at = "free", "ended", None
        row.updated_at = now
        db.flush()
        record_event(db, user.id, "plan.end",
                     {"from_plan": previous[0], "from_state": previous[1]})
        update_grace(db, user, row, from_plan=_from_name(*previous), now=now)
    return row


def _from_name(plan: str, state: str) -> str:
    return "trial" if state == "trial" else plan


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


def pending_upload_bytes(db: Session, user: User) -> int:
    """Space held by unfinished stream uploads (ADR-023) in the families
    `user` owns, so several uploads at once can't go over the plan."""
    from app.models import UploadSession  # noqa: PLC0415

    families = owned_family_ids(db, user)
    if not families:
        return 0
    total = db.scalar(
        select(func.coalesce(func.sum(UploadSession.size_bytes), 0))
        .join(Record, Record.id == UploadSession.record_id)
        .where(Record.family_id.in_(families), UploadSession.expires_at > _now())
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
    isn't included, or it's past the per-category limit. The records kept
    are the ones the owner chose during the grace period, then the oldest."""
    owner = None
    if plan is None:
        owner, plan = family_limits(db, rec.family_id)
        if plan is None:
            return True
    if rec.category not in plan.categories:
        return False
    if plan.records_per_category is None:
        return True
    if owner is None:
        owner = family_owner(db, rec.family_id)
    chosen, _ = keep_choices(db, owner.id) if owner else (set(), set())
    ids = list(db.scalars(
        select(Record.id)
        .where(Record.family_id == rec.family_id, Record.category == rec.category)
        .order_by(Record.created_at, Record.id)
    ))
    return rec.id in _kept_in_category(ids, chosen, plan.records_per_category)


def view_only_ids(db: Session, family_id: str) -> set[str]:
    """Ids of the family's records outside its owner's plan (empty while
    plans are off). For marking records view-only in the app."""
    owner, plan = family_limits(db, family_id)
    if plan is None or owner is None:
        return set()
    chosen, _ = keep_choices(db, owner.id)
    out: list[str] = []
    _family_outside(db, family_id, plan, chosen, out, [], set())
    return set(out)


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
    if storage_used(db, owner) + pending_upload_bytes(db, owner) + size_bytes > plan.storage_bytes:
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
    best = _best_purchase(db, user) if row and row.source in STORE_SOURCES else None
    source, purchase = best if best else (None, None)
    from app.services import app_store

    return {
        "enforced": on,
        "plan": row.plan if row else None,
        "state": row.state if row else None,
        "source": row.source if row else None,
        "ends_at": _aware(row.ends_at).isoformat() if row and row.ends_at else None,
        # ADR-018 phase 3: while set, the app shows the grace banner.
        "grace_ends_at": (_aware(row.grace_ends_at).isoformat()
                          if row and row.grace_ends_at else None),
        "grace_from_plan": row.grace_from_plan if row else None,
        "at_risk": (at_risk(db, user, limits_for(row))
                    if row and row.grace_ends_at else None),
        "limits": plan_json(limits_for(row)) if row else None,
        "usage": usage(db, user),
        "trial_days": get_settings().trial_days,
        # Play subscriptions (phase 2): the id the app sends with a purchase
        # so it can only count for this account, and whether it renews.
        "play_account_id": play_account_id(user),
        "play_product_id": purchase.product_id if source == "play" else None,
        "auto_renewing": purchase.auto_renewing if purchase else None,
        # Apple (phase 5): the appAccountToken the iPhone app gives Apple, and
        # the subscription when the plan comes from Apple.
        "apple_account_token": app_store.account_token(user.id),
        "apple_product_id": purchase.product_id if source == "apple" else None,
        "apple_family_shared": purchase.family_shared if source == "apple" else None,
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


def _apple_entitled(p: ApplePurchase, user: User, now: datetime) -> bool:
    """An Apple subscription gives the plan while Apple says so, it isn't
    refunded or withdrawn, and (for a Sandbox test purchase) the account is
    on the allow-list (ADR-018 phase 5, decision G)."""
    from app.services import app_store

    expires = _aware(p.expires_at)
    return (p.state in app_store.ENTITLED and not p.revoked and expires is not None
            and now < expires + PLAY_NOTICE_SLACK
            and (p.environment == app_store.PRODUCTION or app_store.sandbox_allowed(user.email)))


def _best_purchase(db: Session, user: User, now: datetime | None = None
                   ) -> tuple[str, PlayPurchase | ApplePurchase] | None:
    """The best subscription this account has right now, from Google Play or
    Apple, with its source ("play" or "apple")."""
    from app.services.google_play import PRODUCTS

    now = now or _now()
    live: list[tuple[str, PlayPurchase | ApplePurchase]] = [
        ("play", p) for p in db.scalars(select(PlayPurchase).where(PlayPurchase.user_id == user.id))
        if _entitled(p, now) and p.product_id in PRODUCTS
    ]
    live += [
        ("apple", p) for p in db.scalars(select(ApplePurchase).where(ApplePurchase.user_id == user.id))
        if p.product_id in PRODUCTS and _apple_entitled(p, user, now)
    ]
    if not live:
        return None
    return max(live, key=lambda sp: (PLAN_ORDER.index(PRODUCTS[sp[1].product_id]),
                                     _aware(sp[1].expires_at)))


def _current_purchase(db: Session, user: User, now: datetime | None = None
                      ) -> PlayPurchase | ApplePurchase | None:
    """The best subscription this account has right now (either store)."""
    best = _best_purchase(db, user, now)
    return best[1] if best else None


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


def record_apple_subscription(db: Session, user: User, key_hash: str, sub) -> ApplePurchase:
    """Save what Apple says about one subscription (an
    app_store.Subscription), then set the plan. The caller has already
    checked the subscription belongs to [user]."""
    now = _now()
    row = db.scalars(select(ApplePurchase).where(ApplePurchase.key_hash == key_hash)).first()
    if row is None:
        row = ApplePurchase(key_hash=key_hash, user_id=user.id, product_id=sub.product_id,
                            state="", environment=sub.environment, created_at=now)
        db.add(row)
    row.product_id = sub.product_id or row.product_id
    row.state = sub.status
    row.expires_at = (datetime.fromtimestamp(sub.expires_ms / 1000, tz=timezone.utc)
                      if sub.expires_ms else None)
    row.auto_renewing = sub.auto_renewing
    row.revoked = sub.revoked or sub.status == "REVOKED"
    row.family_shared = sub.family_shared
    row.environment = sub.environment
    row.updated_at = now
    db.flush()
    apply_store_plan(db, user, now=now)
    return row


def apply_store_plan(db: Session, user: User, *, now: datetime | None = None) -> AccountPlan:
    """Set the plan from the account's store subscriptions (Google Play and
    Apple): the best one that is still running, or Free when the last one
    has ended."""
    from app.services.google_play import PRODUCTS

    now = now or _now()
    row = account_plan(db, user, at=now)
    best = _best_purchase(db, user, now)
    before = (row.plan, row.state, row.source)
    if best is not None:
        source, purchase = best
        row.plan, row.state, row.source = PRODUCTS[purchase.product_id], "active", source
        row.ends_at = _aware(purchase.expires_at)
    elif row.source in STORE_SOURCES and row.plan != "free":
        # Expired, refunded, withdrawn or on hold: the plan ends now.
        row.plan, row.state, row.ends_at = "free", "ended", None
    if (row.plan, row.state, row.source) != before:
        row.updated_at = now
        db.flush()
        record_event(db, user.id, "plan.change", {
            "from_plan": before[0], "to_plan": row.plan, "state": row.state,
            "source": row.source,
        })
        # A smaller plan starts the grace period; a big enough one ends it.
        update_grace(db, user, row, from_plan=_from_name(before[0], before[1]), now=now)
    return row


# The Play code's name for it, from before Apple (phase 5).
apply_play_plan = apply_store_plan


# =============================================================================
# Reminders before a plan ends (ADR-018 decision 4)
# =============================================================================


# =============================================================================
# What a plan doesn't keep, and the grace period (ADR-018 phase 3)
# =============================================================================


@dataclass
class Outside:
    """What's outside a plan in the families an owner owns. Ids, categories
    and sizes only: the server never sees what the records say."""

    records: list[str]
    categories: set[str]
    # Files deleted: those on records outside the plan, plus those over the
    # plan's storage on kept records.
    files: list[str]
    file_bytes: int

    def empty(self) -> bool:
        return not self.records and not self.files


def keep_choices(db: Session, owner_id: str) -> tuple[set[str], set[str]]:
    """The record and file ids the owner chose to keep."""
    rows = db.execute(
        select(PlanKeepChoice.kind, PlanKeepChoice.target_id)
        .where(PlanKeepChoice.owner_user_id == owner_id)
    ).all()
    return ({t for k, t in rows if k == "record"}, {t for k, t in rows if k == "file"})


def _kept_in_category(ids: list[str], chosen: set[str], limit: int | None) -> set[str]:
    """[ids] oldest first: the chosen ones, then the oldest, up to [limit]."""
    if limit is None:
        return set(ids)
    picked = [i for i in ids if i in chosen][:limit]
    rest = [i for i in ids if i not in chosen]
    return set(picked + rest[: max(0, limit - len(picked))])


def _family_outside(db: Session, family_id: str, plan: Plan, chosen: set[str],
                    out: list[str], kept: list[str], categories: set[str]) -> None:
    rows = db.execute(
        select(Record.id, Record.category)
        .where(Record.family_id == family_id)
        .order_by(Record.created_at, Record.id)
    ).all()
    by_category: dict[str, list[str]] = {}
    for rid, category in rows:
        by_category.setdefault(category, []).append(rid)
    for category, ids in by_category.items():
        keep = (set() if category not in plan.categories
                else _kept_in_category(ids, chosen, plan.records_per_category))
        for rid in ids:
            if rid in keep:
                kept.append(rid)
            else:
                out.append(rid)
                categories.add(category)


def outside_plan(db: Session, owner: User, plan: Plan, *, use_choices: bool = True,
                 chosen: tuple[set[str], set[str]] | None = None) -> Outside:
    """Everything in the owner's families that [plan] doesn't keep. [chosen]
    replaces the saved choices (to check new ones before saving them)."""
    if chosen is not None:
        chosen_records, chosen_files = chosen
    elif use_choices:
        chosen_records, chosen_files = keep_choices(db, owner.id)
    else:
        chosen_records, chosen_files = set(), set()
    families = owned_family_ids(db, owner)
    out_records: list[str] = []
    kept_records: list[str] = []
    categories: set[str] = set()
    for family_id in families:
        _family_outside(db, family_id, plan, chosen_records, out_records, kept_records,
                        categories)
    if not families:
        return Outside([], set(), [], 0)
    files = db.execute(
        select(RecordAttachment.id, RecordAttachment.record_id, RecordAttachment.size_bytes)
        .join(Record, Record.id == RecordAttachment.record_id)
        .where(Record.family_id.in_(families))
        .order_by(RecordAttachment.created_at, RecordAttachment.id)
    ).all()
    gone = set(out_records)
    out_files = [(fid, size) for fid, rid, size in files if rid in gone]
    on_kept = [(fid, size) for fid, rid, size in files if rid not in gone]
    # Chosen files first, then the oldest, while they fit in the plan.
    order = ([f for f in on_kept if f[0] in chosen_files]
             + [f for f in on_kept if f[0] not in chosen_files])
    used = 0
    for fid, size in order:
        if used + (size or 0) <= plan.storage_bytes:
            used += size or 0
        else:
            out_files.append((fid, size))
    return Outside(out_records, categories, [f for f, _ in out_files],
                   sum(s or 0 for _, s in out_files))


def at_risk(db: Session, user: User, plan: Plan | None = None) -> dict:
    """What [plan] (Free by default) wouldn't keep: counts and sizes only."""
    row = db.get(AccountPlan, user.id)
    in_grace = row is not None and row.grace_ends_at is not None
    out = outside_plan(db, user, plan or PLANS["free"], use_choices=in_grace)
    return {"records": len(out.records), "categories": len(out.categories),
            "files": len(out.files), "storage_mb": _mb(out.file_bytes)}


def _mb(size: int) -> int:
    """Whole MB, but never 0 for something that isn't empty."""
    return 0 if size <= 0 else max(1, round(size / MB))


def update_grace(db: Session, user: User, row: AccountPlan, *, from_plan: str,
                 now: datetime | None = None) -> None:
    """Start the grace period when something is outside the plan, or end it
    when nothing is. The deletion date never moves once set."""
    now = now or _now()
    out = outside_plan(db, user, limits_for(row), use_choices=row.grace_ends_at is not None)
    if out.empty():
        if row.grace_ends_at is not None:
            row.grace_ends_at, row.grace_from_plan = None, None
            _clear_choices(db, user.id)
            record_event(db, user.id, "plan.grace_end", {"reason": "nothing_outside"})
        if row.state == "grace":
            row.state = "ended"
        row.updated_at = now
        db.flush()
        return
    if row.grace_ends_at is None:
        _clear_choices(db, user.id)
        row.grace_ends_at = now + timedelta(days=get_settings().plan_grace_days)
        row.grace_from_plan = from_plan
        record_event(db, user.id, "plan.grace_start", {
            "from_plan": from_plan, "records": len(out.records),
            "categories": len(out.categories), "files": len(out.files),
        })
    if row.plan == "free" and row.state in ("ended", "grace"):
        row.state = "grace"
    row.updated_at = now
    db.flush()


def _clear_choices(db: Session, owner_id: str) -> None:
    db.execute(delete(PlanKeepChoice).where(PlanKeepChoice.owner_user_id == owner_id))


def _grace_row(db: Session, user: User) -> AccountPlan:
    if not enforced():
        raise HTTPException(status_code=409, detail="Plans aren't switched on.")
    row = account_plan(db, user)
    if row.grace_ends_at is None:
        raise HTTPException(status_code=409, detail="Nothing is waiting to be deleted.")
    return row


def grace_view(db: Session, user: User) -> dict:
    """For "Choose what to keep": every record and file in the owner's
    families, by id, with what the plan keeps now. The app shows titles from
    its own decrypted copy."""
    row = _grace_row(db, user)
    plan = limits_for(row)
    out = outside_plan(db, user, plan)
    gone_records, gone_files = set(out.records), set(out.files)
    chosen_records, chosen_files = keep_choices(db, user.id)
    families = []
    for family_id in owned_family_ids(db, user):
        recs = db.execute(
            select(Record.id, Record.category)
            .where(Record.family_id == family_id)
            .order_by(Record.created_at, Record.id)
        ).all()
        files = db.execute(
            select(RecordAttachment.id, RecordAttachment.record_id, RecordAttachment.size_bytes)
            .join(Record, Record.id == RecordAttachment.record_id)
            .where(Record.family_id == family_id)
            .order_by(RecordAttachment.created_at, RecordAttachment.id)
        ).all()
        families.append({
            "family_id": family_id,
            "records": [{
                "id": rid, "category": category,
                "keepable": category in plan.categories,
                "kept": rid not in gone_records, "chosen": rid in chosen_records,
            } for rid, category in recs],
            "files": [{
                "id": fid, "record_id": rid, "size_bytes": size or 0,
                "kept": fid not in gone_files, "chosen": fid in chosen_files,
            } for fid, rid, size in files],
        })
    return {
        "grace_ends_at": _aware(row.grace_ends_at).isoformat(),
        "grace_from_plan": row.grace_from_plan,
        "limits": plan_json(plan),
        "at_risk": {"records": len(out.records), "categories": len(out.categories),
                    "files": len(out.files), "storage_mb": _mb(out.file_bytes)},
        "families": families,
    }


def set_keep_choices(db: Session, user: User, record_ids: list[str],
                     file_ids: list[str]) -> dict:
    """Replace the owner's choices. Only the owner's own families, only
    categories the plan includes, within its limits and storage."""
    row = _grace_row(db, user)
    plan = limits_for(row)
    families = owned_family_ids(db, user)
    records = {rid: (fam, cat) for rid, fam, cat in db.execute(
        select(Record.id, Record.family_id, Record.category)
        .where(Record.id.in_(set(record_ids)), Record.family_id.in_(families))
    ).all()} if record_ids and families else {}
    if len(records) != len(set(record_ids)):
        raise HTTPException(status_code=404, detail="record not found")
    per_category: dict[tuple[str, str], int] = {}
    for fam, cat in records.values():
        if cat not in plan.categories:
            raise HTTPException(status_code=422, detail=(
                f"{_category_name(cat)} isn't included in the {plan.name} plan, "
                "so its records can't be kept."))
        per_category[(fam, cat)] = per_category.get((fam, cat), 0) + 1
    limit = plan.records_per_category
    if limit is not None and any(n > limit for n in per_category.values()):
        raise HTTPException(status_code=422, detail=(
            f"The {plan.name} plan keeps up to {limit} records in each category."))

    # Files must be on records that stay, and fit in the plan's storage.
    unique_files = set(file_ids)
    files = db.execute(
        select(RecordAttachment.id, RecordAttachment.record_id, RecordAttachment.size_bytes)
        .join(Record, Record.id == RecordAttachment.record_id)
        .where(RecordAttachment.id.in_(unique_files), Record.family_id.in_(families))
    ).all() if unique_files and families else []
    if len(files) != len(unique_files):
        raise HTTPException(status_code=404, detail="file not found")
    leaving = set(outside_plan(db, user, plan, chosen=(set(records), set())).records)
    if any(rid in leaving for _, rid, _ in files):
        raise HTTPException(status_code=422,
                            detail="Files can only be kept on records that are kept.")
    if sum(size or 0 for _, _, size in files) > plan.storage_bytes:
        raise HTTPException(status_code=422, detail=(
            f"These files are more than the {plan.name} plan's storage."
            if plan.storage_bytes else
            f"The {plan.name} plan doesn't include document storage, so files can't be kept."))

    _clear_choices(db, user.id)
    for rid in records:
        db.add(PlanKeepChoice(owner_user_id=user.id, kind="record", target_id=rid))
    for fid, _, _ in files:
        db.add(PlanKeepChoice(owner_user_id=user.id, kind="file", target_id=fid))
    db.flush()
    record_event(db, user.id, "plan.keep", {"records": len(records), "files": len(files)})
    return grace_view(db, user)


def downgrade_preview(db: Session, user: User, plan_id: str) -> dict:
    """What moving to [plan_id] would delete, for the warning screen."""
    if plan_id not in PLANS:
        raise HTTPException(status_code=422, detail="unknown plan")
    out = outside_plan(db, user, PLANS[plan_id], use_choices=False)
    return {"plan": plan_id, "records": len(out.records),
            "categories": sorted(out.categories), "files": len(out.files),
            "storage_mb": _mb(out.file_bytes)}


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
    plan, or a store subscription that won't renew, ends. Once per day each."""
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
        if row.source in STORE_SOURCES:
            purchase = _current_purchase(db, user, now)
            if purchase is not None and purchase.auto_renewing:
                continue  # the store renews it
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
                       f"{text}\n\nOpen the Tijori app and go to Account → Your plan.\n")
        except DeliveryError:
            pass  # the push went; tomorrow's reminder tries email again
        record_event(db, None, "plan.reminder", {"user_id": user.id, "days": days})
        result["sent"] += 1
    return result


# =============================================================================
# The grace period: moving plans on, and notices (ADR-018 phase 3)
# =============================================================================

# Days before the deletion date that the owner is reminded.
GRACE_REMINDER_DAYS = (7, 1)


def _day(value: datetime) -> str:
    return f"{value.day} {value.strftime('%b %Y')}"


def _counts(records: int, categories: int, files: int, storage_mb: int) -> str:
    parts = []
    if records:
        parts.append(f"{records} record{'s' if records != 1 else ''} in {categories} "
                     f"categor{'ies' if categories != 1 else 'y'}")
    if files:
        size = f" ({storage_mb} MB)" if storage_mb else ""
        parts.append(f"{files} document{'s' if files != 1 else ''}{size}")
    return " and ".join(parts)


def grace_start_text(from_plan: str | None, deletion: datetime, risk: dict) -> str:
    what = "free trial" if from_plan == "trial" else "plan"
    return (f"Your Tijori {what} has changed. {_counts(**risk)} are outside your plan: "
            f"they're view-only now and will be permanently deleted on {_day(deletion)} "
            "unless you subscribe. You can choose what to keep and download your data "
            "in the app.")


def grace_reminder_text(deletion: datetime, days: int, risk: dict) -> str:
    when = ("tomorrow" if days == 1 else f"in {days} days" if days > 1
            else "within a day")
    return (f"{_counts(**risk)} will be permanently deleted {when}, on {_day(deletion)}. "
            "Subscribe in the app to keep them, or download your data first.")


def _dispatch_once(db: Session, user_id: str, kind: str, sent_on: str, *,
                   ever: bool, at: datetime | None = None) -> bool:
    """Record that a notice is going out. False when it already went (today,
    or ever when [ever])."""
    from sqlalchemy.exc import IntegrityError

    from app.models import ReminderDispatch

    if ever and db.scalars(select(ReminderDispatch.id).where(
            ReminderDispatch.user_id == user_id, ReminderDispatch.kind == kind)).first():
        return False
    db.add(ReminderDispatch(user_id=user_id, kind=kind, sent_on=sent_on,
                            created_at=at or _now()))
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        return False
    return True


def _tell(db: Session, user: User, subject: str, text: str) -> None:
    from app.services.notifications import DeliveryError, send_email
    from app.services.push import notify_user

    notify_user(db, user.id, "plan_ending", body=text)
    try:
        send_email(user.email, subject,
                   f"{text}\n\nOpen the Tijori app and go to Account → Your plan.\n")
    except DeliveryError:
        pass  # the push went


def move_plans_on(db: Session, *, at: datetime | None = None) -> int:
    """Daily: end trials and plans that are over, and start the grace period
    for anyone with something outside their plan (also accounts whose plan
    ended before phase 3). Returns how many accounts are in grace."""
    if not enforced():
        return 0
    now = at or _now()
    in_grace = 0
    for user in db.scalars(select(User).where(User.status == "active")).all():
        row = account_plan(db, user, at=now)
        # Re-check grace too: it ends once the owner has deleted or the
        # plan has room for everything.
        if row.grace_ends_at is not None or row.state == "ended":
            update_grace(db, user, row, from_plan=row.grace_from_plan or "free", now=now)
        db.commit()
        if row.grace_ends_at is not None:
            in_grace += 1
    return in_grace


def send_grace_notices(db: Session, *, at: datetime | None = None) -> dict[str, int]:
    """Daily: when grace starts, tell the owner, family members whose records
    are affected and people those records are shared with; then remind the
    owner 7 and 1 days before the deletion date. Counts only, never titles."""
    result = {"sent": 0}
    if not enforced():
        return result
    now = at or _now()
    today = now.date().isoformat()
    rows = db.scalars(select(AccountPlan).where(AccountPlan.grace_ends_at.is_not(None))).all()
    for row in rows:
        owner = db.get(User, row.user_id)
        if owner is None or owner.status != "active":
            continue
        deletion = _aware(row.grace_ends_at)
        out = outside_plan(db, owner, limits_for(row))
        if out.empty():
            continue
        risk = {"records": len(out.records), "categories": len(out.categories),
                "files": len(out.files), "storage_mb": _mb(out.file_bytes)}
        key = deletion.date().isoformat()
        if _dispatch_once(db, owner.id, f"grace_{key}", today, ever=True):
            _tell(db, owner, "Some of your Tijori records will be deleted",
                  grace_start_text(row.grace_from_plan, deletion, risk))
            record_event(db, None, "plan.grace_notice", {"user_id": owner.id})
            result["sent"] += 1
            result["sent"] += _tell_others(db, owner, out, deletion, today)
        # 7 days and 1 day before; each once per grace period, and late
        # rather than never if a day's run was missed. The deletion job
        # waits until the last one has gone (final_warning_sent_at).
        days = (deletion.date() - now.date()).days
        step = next((d for d in sorted(GRACE_REMINDER_DAYS) if days <= d), None)
        if step is not None and _dispatch_once(
                db, owner.id, final_warning_kind(deletion, step), today, ever=True, at=now):
            _tell(db, owner, "Your Tijori records will be deleted soon",
                  grace_reminder_text(deletion, days, risk))
            record_event(db, None, "plan.grace_reminder", {"user_id": owner.id, "days": days})
            result["sent"] += 1
    return result


def final_warning_kind(deletion: datetime, days: int = 1) -> str:
    """The reminder's dispatch kind: one per grace period and step."""
    return f"ge{days}_{_aware(deletion).date().isoformat()}"


def final_warning_sent_at(db: Session, user_id: str, deletion: datetime) -> datetime | None:
    """When the last reminder before [deletion] went out, if it has."""
    from app.models import ReminderDispatch

    sent = db.scalars(select(ReminderDispatch.created_at).where(
        ReminderDispatch.user_id == user_id,
        ReminderDispatch.kind == final_warning_kind(deletion, min(GRACE_REMINDER_DAYS)),
    )).first()
    return _aware(sent)


def _tell_others(db: Session, owner: User, out: Outside, deletion: datetime,
                 today: str) -> int:
    """Family members who added the records, and people they're shared with."""
    added: dict[str, int] = {}
    for (by,) in db.execute(select(Record.owner_user_id)
                            .where(Record.id.in_(out.records))).all():
        if by != owner.id:
            added[by] = added.get(by, 0) + 1
    shared: dict[str, int] = {}
    for (recipient,) in db.execute(
            select(ShareGrant.recipient_user_id).where(
                ShareGrant.record_id.in_(out.records), ShareGrant.status == "active")).all():
        if recipient != owner.id:
            shared[recipient] = shared.get(recipient, 0) + 1
    sent = 0
    # One notice per person per owner's grace period; the kind fits 32 chars.
    kind = f"gs_{deletion.date().isoformat()}_{owner.id[:8]}"
    for user_id in set(added) | set(shared):
        person = db.get(User, user_id)
        if person is None or person.status != "active":
            continue
        if not _dispatch_once(db, user_id, kind, today, ever=True):
            continue
        parts = []
        if added.get(user_id):
            n = added[user_id]
            parts.append(f"{n} record{'s' if n != 1 else ''} you added to a family")
        if shared.get(user_id):
            n = shared[user_id]
            parts.append(f"{n} record{'s' if n != 1 else ''} shared with you")
        text = (f"The family owner's Tijori plan has changed. {' and '.join(parts)} "
                f"will be permanently deleted on {_day(deletion)} unless they subscribe.")
        _tell(db, person, "Some Tijori records will be deleted", text)
        sent += 1
    return sent
