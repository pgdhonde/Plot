"""Firms behind a partner portal (ADR-017 slice 4).

A portal is a partner with one API key that acts for many firms. On every
call it names the acting firm in three headers. Each firm becomes its own
row in `partners` (parent_id = the portal, external_id = the Firm-Id), so
connections, deliveries, requests, shares, the access log and reports all
belong to the firm, exactly as they do for a direct partner. A firm row has
no usable API key of its own.
"""
from __future__ import annotations

import ipaddress
import re
import secrets
import socket
import unicodedata
from datetime import timedelta
from urllib.parse import unquote, urlsplit

from fastapi import HTTPException
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import (
    Partner,
    PartnerAccessLog,
    PartnerConnection,
    PartnerDelivery,
    PartnerReport,
    PartnerRequest,
    PartnerShare,
    SupportThread,
)
from app.services.audit import record_event
from app.services.partner_inbox import now

settings = get_settings()

# The firm kinds a portal may name (ADR-017 decision 4), and the categories
# each may use. A firm gets these, narrowed to the portal's own categories.
FIRM_KINDS: dict[str, list[str]] = {
    "ca": ["tax", "investments", "bank", "savings", "companies", "ids", "loans"],
    "mfd": ["investments", "insurance", "ids", "bank"],
    "insurance_planner": ["insurance", "health", "ids"],
    "lawyer": ["legal", "evidence", "wills", "property"],
    # Added 2026-12-18 (ADR-017 decision 4, approved by the product owner).
    "investment_advisor": ["investments", "savings", "insurance", "bank", "ids"],
    "wealth_manager": ["investments", "savings", "insurance", "bank", "property", "tax", "ids"],
    "family_office": ["investments", "savings", "insurance", "bank", "property", "companies",
                      "tax", "wills", "legal", "ids"],
    "bank": ["bank", "savings", "loans", "ids"],
    "nbfc": ["loans", "bank", "property", "vehicles", "ids"],
    "estate_agent": ["property", "ids"],
    "property_consultant": ["property", "legal", "ids"],
    "professional_services": ["legal", "companies", "ids"],
    "corporate_hr": ["career", "insurance", "ids"],
    "residential_society": ["property", "utilities", "vehicles", "ids"],
}
_KIND_ALIASES = {
    "insurance": "insurance_planner", "advocate": "lawyer",
    "investment_adviser": "investment_advisor", "builder": "property_consultant",
    "hr": "corporate_hr",
}

_FIRM_ID = re.compile(r"[A-Za-z0-9-]{1,40}")
_NAME_MIN, _NAME_MAX = 2, 100
# Data tables whose rows belong to a partner (moved by assign_portal_data).
_OWNED = (
    PartnerConnection, PartnerDelivery, PartnerRequest, PartnerShare,
    PartnerAccessLog, PartnerReport, SupportThread,
)


def firms_on() -> bool:
    """TIJORI_PARTNER_FIRMS is on for this server."""
    return (settings.partner_firms or "").strip().lower() == "on"


def is_portal(partner: Partner) -> bool:
    return bool(partner.key_url) and partner.parent_id is None


def set_categories(db: Session, partner: Partner, categories: list[str]) -> list[str]:
    """Set a direct partner's or a portal's own categories. A portal's firms
    get their firm type's categories narrowed to the new list, at once (both
    wider and narrower). Returns the firm ids whose categories changed.
    Audited; commits."""
    if partner.parent_id is not None:
        raise ValueError("a firm's categories come from its type and its portal")
    before = list(partner.allowed_categories or [])
    partner.allowed_categories = list(dict.fromkeys(categories))
    allowed = set(partner.allowed_categories)
    changed: list[str] = []
    for firm in db.scalars(select(Partner).where(Partner.parent_id == partner.id)).all():
        wanted = [c for c in FIRM_KINDS.get(firm.kind, []) if c in allowed]
        if wanted != list(firm.allowed_categories or []):
            firm.allowed_categories = wanted
            changed.append(firm.id)
    db.commit()
    record_event(db, None, "partner.categories_updated", {
        "partner_id": partner.id, "before": before,
        "after": partner.allowed_categories, "firms_changed": changed,
    })
    return changed


class FirmHeaderError(ValueError):
    """A firm header that isn't acceptable; the message is safe to return."""


def parse_kind(raw: str | None) -> str:
    value = re.sub(r"[\s_-]+", "_", (raw or "").strip().lower())
    value = _KIND_ALIASES.get(value, value)
    if value not in FIRM_KINDS:
        raise FirmHeaderError(
            f"X-Tijori-Firm-Type must be one of: {', '.join(sorted(FIRM_KINDS))}")
    return value


def parse_firm_id(raw: str | None) -> str:
    value = (raw or "").strip()
    if not _FIRM_ID.fullmatch(value):
        raise FirmHeaderError("X-Tijori-Firm-Id must be 1-40 letters, digits or '-'")
    return value


def parse_name(raw: str | None) -> str:
    """Percent-decoded UTF-8; 2-100 characters; no control or formatting
    characters (they can hide or reorder text); may not contain "Tijori"."""
    try:
        value = unquote(raw or "", encoding="utf-8", errors="strict").strip()
    except UnicodeDecodeError:
        raise FirmHeaderError("X-Tijori-Firm-Name must be percent-encoded UTF-8") from None
    value = unicodedata.normalize("NFC", value)
    if any(unicodedata.category(ch) in {"Cc", "Cf", "Zl", "Zp"} for ch in value):
        raise FirmHeaderError("X-Tijori-Firm-Name has control characters")
    if not _NAME_MIN <= len(value) <= _NAME_MAX:
        raise FirmHeaderError(f"X-Tijori-Firm-Name must be {_NAME_MIN}-{_NAME_MAX} characters")
    if "tijori" in value.casefold():
        raise FirmHeaderError("X-Tijori-Firm-Name may not contain 'Tijori'")
    return value


def _firm(db: Session, portal: Partner, firm_id: str) -> Partner | None:
    return db.scalars(select(Partner).where(
        Partner.parent_id == portal.id, Partner.external_id == firm_id,
    )).first()


def _new_firm(portal: Partner, firm_id: str, name: str, kind: str) -> Partner:
    allowed = set(portal.allowed_categories or [])
    return Partner(
        name=name,
        kind=kind,
        # Never usable as an API key: no one knows a secret for this hash,
        # and authenticate_partner refuses firm rows anyway.
        key_prefix="f" + secrets.token_hex(7),
        key_hash=secrets.token_hex(32),
        allowed_categories=[c for c in FIRM_KINDS[kind] if c in allowed],
        parent_id=portal.id,
        external_id=firm_id,
    )


def resolve_firm(
    db: Session, portal: Partner, firm_id: str | None, name: str | None, kind: str | None
) -> Partner:
    """The firm acting through [portal], created the first time its Firm-Id
    is seen. Raises HTTPException with the status the caller should get."""
    try:
        fid, fname, fkind = parse_firm_id(firm_id), parse_name(name), parse_kind(kind)
    except FirmHeaderError as e:
        raise HTTPException(status_code=400, detail=str(e)) from None

    firm = _firm(db, portal, fid)
    if firm is None:
        since = now() - timedelta(days=1)
        added_today = db.scalar(select(func.count()).select_from(Partner).where(
            Partner.parent_id == portal.id, Partner.created_at >= since,
        )) or 0
        if added_today >= settings.partner_portal_new_firms_per_day:
            record_event(db, None, "partner.firm_limit", {"portal_id": portal.id})
            raise HTTPException(status_code=429, detail="too many new firms today")
        firm = _new_firm(portal, fid, fname, fkind)
        db.add(firm)
        try:
            db.commit()
        except IntegrityError:
            # Another call created it at the same moment.
            db.rollback()
            firm = _firm(db, portal, fid)
            if firm is None:
                raise
        else:
            record_event(db, None, "partner.firm_created", {
                "portal_id": portal.id, "partner_id": firm.id, "firm_id": fid,
                "kind": fkind, "categories": firm.allowed_categories,
            })

    if firm.status != "active":
        # A switched-off Firm-Id can't be used again.
        raise HTTPException(status_code=403, detail="this firm is switched off")
    if firm.kind != fkind:
        # A firm's type sets its categories, so it can't change by header.
        raise HTTPException(status_code=409, detail="this firm's type can't change")
    if firm.name != fname:
        firm.previous_name, firm.name, firm.renamed_at = firm.name, fname, now()
        db.commit()
        record_event(db, None, "partner.firm_renamed",
                     {"portal_id": portal.id, "partner_id": firm.id})
    return firm


def disable_firm(db: Session, firm: Partner, by: str) -> int:
    """Switch a firm off for good (by the portal or the Tijori team): access
    stops at once and its live shares are erased. Returns shares ended.
    Commits."""
    from app.services import partner_shares  # noqa: PLC0415

    firm.status = "revoked"
    ended = partner_shares.end_for_partner(db, firm.id)
    db.commit()
    record_event(db, None, "partner.firm_disabled", {
        "portal_id": firm.parent_id, "partner_id": firm.id, "by": by,
        "shares_ended": ended,
    })
    return ended


# ---------------------------------------------------------------- key address


class KeyUrlError(ValueError):
    pass


def _public_ip(value: str) -> bool:
    ip = ipaddress.ip_address(value.split("%", 1)[0])
    return ip.is_global and not ip.is_multicast


def resolve_host(host: str, port: int) -> list:
    """The host's addresses (tests replace this)."""
    return socket.getaddrinfo(host, port, proto=socket.IPPROTO_TCP)


def check_key_url(url: str, resolve=None) -> str:
    """The portal's key address: HTTPS, a public domain name (not an IP
    address), no user, password, query or fragment, resolving only to public
    addresses. Returns it without a trailing '/'."""
    url = url.strip()
    parts = urlsplit(url)
    if parts.scheme != "https":
        raise KeyUrlError("the address must start with https://")
    host = parts.hostname or ""
    if not host or "." not in host:
        raise KeyUrlError("the address needs a public domain name")
    if parts.username or parts.password or parts.query or parts.fragment:
        raise KeyUrlError("no user, password, ?query or #fragment in the address")
    try:
        ipaddress.ip_address(host)
    except ValueError:
        pass
    else:
        raise KeyUrlError("use the domain name, not an IP address")
    if len(url) > 300:
        raise KeyUrlError("the address is too long")
    try:
        infos = (resolve or resolve_host)(host, parts.port or 443)
    except OSError:
        raise KeyUrlError(f"{host} doesn't resolve") from None
    addresses = {info[4][0] for info in infos}
    if not addresses or not all(_public_ip(a) for a in addresses):
        raise KeyUrlError(f"{host} resolves to a private or local address")
    return url.rstrip("/")


# ---------------------------------------------------------------- operator


def set_portal(db: Session, partner: Partner, key_url: str) -> str:
    """Mark [partner] as a portal with this key address. Returns the old
    address ('' if it wasn't a portal). Commits."""
    if partner.parent_id is not None:
        raise KeyUrlError("that is a firm, not a portal")
    old = partner.key_url
    partner.key_url = key_url
    db.commit()
    record_event(db, None, "partner.portal_set", {
        "partner_id": partner.id, "key_url": key_url, "previous_key_url": old,
    })
    return old


def assign_portal_data(
    db: Session, portal: Partner, firm_id: str, name: str, kind: str
) -> tuple[Partner, dict[str, int]]:
    """Move everything the portal did before slice 4 to its one firm.
    Refuses if the portal already has another firm. Commits."""
    fid, fname, fkind = parse_firm_id(firm_id), parse_name(name), parse_kind(kind)
    others = db.scalars(select(Partner).where(
        Partner.parent_id == portal.id, Partner.external_id != fid,
    )).first()
    if others is not None:
        raise FirmHeaderError(
            "this portal already has another firm; its old data can't be given to one firm")
    firm = _firm(db, portal, fid)
    if firm is None:
        firm = _new_firm(portal, fid, fname, fkind)
        db.add(firm)
        db.flush()
    moved: dict[str, int] = {}
    for model in _OWNED:
        result = db.execute(
            update(model).where(model.partner_id == portal.id).values(partner_id=firm.id)
        )
        moved[model.__tablename__] = result.rowcount or 0
    db.commit()
    record_event(db, None, "partner.portal_data_assigned", {
        "portal_id": portal.id, "partner_id": firm.id, "firm_id": fid, "moved": moved,
    })
    return firm, moved
