"""Staff keys of firms behind a portal, fetched by Tijori (ADR-017 slice 4).

Each staff member makes an X25519 key pair on their own device; the private
key never leaves it. Tijori never accepts these public keys from the API:
it fetches them itself from the portal's key address, set once by the Tijori
team (`set-partner-portal`). So a stolen portal API key can't add or swap a
key; only the portal's own server, reached over HTTPS at that address, can.

The portal's answer to `GET <key-url>/<firm id>/keys`:

    {"keys": [{"key_id": "anil-1", "public_key": "<base64, 32 bytes>",
               "version": 1, "role": "head"},
              {"key_id": "priya-1", "public_key": "<base64, 32 bytes>",
               "version": 1}, ...]}

"role" is optional: "head" marks the firm head (at most one key), who
receives a customer's shares while no staff is assigned to them; "staff"
or no role is an ordinary staff key.

A fetch that breaks any rule (format, more than 20 keys, more than one
head, more than 3 new or changed keys a day) changes nothing; the last good
keys stay in use.
"""
from __future__ import annotations

import base64
import binascii
import json
import logging
import re
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from urllib.parse import quote

from sqlalchemy import or_, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import Partner, PartnerStaffKey
from app.services.audit import record_event
from app.services.notifications import DeliveryError, send_email
from app.services.partner_firms import KeyUrlError, check_key_url
from app.services.partner_inbox import now

log = logging.getLogger(__name__)
settings = get_settings()

TIMEOUT_SECONDS = 5
MAX_ANSWER_BYTES = 64 * 1024
CHECK_FIRM_ID = "TIJORI-CHECK"
_KEY_ID = re.compile(r"[A-Za-z0-9._-]{1,64}")


class KeyFetchError(Exception):
    """Why a fetch changed nothing; safe to log and audit (no key material)."""


@dataclass(frozen=True)
class FetchedKey:
    key_id: str
    public_key: bytes
    version: int
    is_head: bool = False


@dataclass
class KeyChanges:
    added: list[str] = field(default_factory=list)
    changed: list[str] = field(default_factory=list)
    removed: list[str] = field(default_factory=list)
    # The firm head moved: (before, after) key ids, "" for none.
    head: tuple[str, str] | None = None

    @property
    def any(self) -> bool:
        return bool(self.added or self.changed or self.removed or self.head)


# ---------------------------------------------------------------- fetching


class _NoRedirects(urllib.request.HTTPRedirectHandler):
    """A redirect could send the call anywhere, so it fails instead."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: ANN001, ARG002
        return None


# The default HTTPS handler checks the certificate and the host name.
_opener = urllib.request.build_opener(_NoRedirects)


def _get(url: str) -> tuple[int, bytes]:
    """(status, body) of one HTTPS GET with the rules above. 404 is returned,
    not raised (an unknown firm)."""
    req = urllib.request.Request(  # noqa: S310 - https only, checked by check_key_url
        url, headers={"Accept": "application/json", "User-Agent": "Tijori-key-fetch/1"},
    )
    try:
        with _opener.open(req, timeout=TIMEOUT_SECONDS) as res:
            body = res.read(MAX_ANSWER_BYTES + 1)
            status = res.status
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return 404, b""
        raise KeyFetchError(f"the portal answered HTTP {exc.code}") from None
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        reason = getattr(exc, "reason", exc)
        raise KeyFetchError(f"the portal can't be reached ({type(reason).__name__})") from None
    if len(body) > MAX_ANSWER_BYTES:
        raise KeyFetchError("the portal's answer is too large")
    return status, body


def parse_keys(body: bytes) -> list[FetchedKey]:
    try:
        data = json.loads(body)
    except (ValueError, UnicodeDecodeError):
        raise KeyFetchError("the portal's answer is not JSON") from None
    items = data.get("keys") if isinstance(data, dict) else None
    if not isinstance(items, list):
        raise KeyFetchError('the portal\'s answer has no "keys" list')
    if len(items) > settings.partner_firm_max_staff_keys:
        raise KeyFetchError(
            f"more than {settings.partner_firm_max_staff_keys} keys for one firm")
    keys: list[FetchedKey] = []
    for item in items:
        if not isinstance(item, dict):
            raise KeyFetchError("each key must be an object")
        key_id, raw, version = item.get("key_id"), item.get("public_key"), item.get("version")
        if not isinstance(key_id, str) or not _KEY_ID.fullmatch(key_id):
            raise KeyFetchError("key_id must be 1-64 letters, digits, '.', '_' or '-'")
        if not isinstance(version, int) or isinstance(version, bool) or version < 1:
            raise KeyFetchError("version must be a whole number from 1")
        try:
            public = base64.b64decode(raw if isinstance(raw, str) else "", validate=True)
        except (binascii.Error, ValueError):
            public = b""
        if len(public) != 32:
            raise KeyFetchError("public_key must be 32 bytes of base64 (X25519)")
        role = item.get("role", "staff")
        if role not in ("staff", "head"):
            raise KeyFetchError('role must be "head" or "staff"')
        keys.append(FetchedKey(key_id, public, version, role == "head"))
    if sum(k.is_head for k in keys) > 1:
        raise KeyFetchError("more than one key has role head")
    if len({k.key_id for k in keys}) != len(keys):
        raise KeyFetchError("the same key_id appears twice")
    if len({k.public_key for k in keys}) != len(keys):
        raise KeyFetchError("the same public key appears twice")
    return keys


def fetch_keys(key_url: str, firm_id: str, *, missing_ok: bool = False) -> list[FetchedKey]:
    """The firm's staff keys from the portal. Rechecks the address (HTTPS,
    public addresses only) on every fetch. A 404 is a failed fetch, so a
    glitch on the portal can't wipe a firm's keys; only the setup check
    (missing_ok) takes it as "no keys"."""
    try:
        base = check_key_url(key_url)
    except KeyUrlError as e:
        raise KeyFetchError(str(e)) from None
    status, body = _get(f"{base}/{quote(firm_id, safe='')}/keys")
    if status == 404:
        if missing_ok:
            return []
        raise KeyFetchError("the portal doesn't know this firm (HTTP 404)")
    if status != 200:
        raise KeyFetchError(f"the portal answered HTTP {status}")
    return parse_keys(body)


def check_portal(key_url: str) -> None:
    """The one test call when the address is set: a made-up firm must get a
    valid answer (an empty list) or 404."""
    fetch_keys(key_url, CHECK_FIRM_ID, missing_ok=True)


# ---------------------------------------------------------------- applying


def _since(at: datetime) -> datetime:
    return at - timedelta(days=1)


def apply_keys(db: Session, firm: Partner, keys: list[FetchedKey]) -> KeyChanges:
    """Make the firm's stored keys match [keys]. All or nothing: over the
    daily limit for new or changed keys, nothing changes. Commits."""
    at = now()
    rows = {r.key_id: r for r in db.scalars(
        select(PartnerStaffKey).where(PartnerStaffKey.partner_id == firm.id)).all()}
    changes = KeyChanges()
    for k in keys:
        row = rows.get(k.key_id)
        if row is None or row.status != "active":
            changes.added.append(k.key_id)
        elif row.public_key != k.public_key:
            changes.changed.append(k.key_id)
    wanted = {k.key_id for k in keys}
    changes.removed = [r.key_id for r in rows.values()
                       if r.status == "active" and r.key_id not in wanted]
    head_before = next((r.key_id for r in rows.values()
                        if r.status == "active" and r.is_head), "")
    head_after = next((k.key_id for k in keys if k.is_head), "")
    if head_before != head_after:
        changes.head = (head_before, head_after)
    if not changes.any:
        return changes

    fresh = len(changes.added) + len(changes.changed)
    if fresh:
        since = _since(at)
        recent = sum(
            1 for r in rows.values()
            if r.first_seen_at and r.first_seen_at >= since
            or r.changed_at and r.changed_at >= since
        )
        if recent + fresh > settings.partner_firm_new_keys_per_day:
            record_event(db, None, "partner.staff_keys_limit", {
                "partner_id": firm.id, "new_or_changed": fresh, "recent": recent})
            raise KeyFetchError(
                f"more than {settings.partner_firm_new_keys_per_day} new or changed "
                "keys for this firm today")

    by_id = {k.key_id: k for k in keys}
    for key_id in changes.added:
        k, row = by_id[key_id], rows.get(key_id)
        if row is None:
            db.add(PartnerStaffKey(partner_id=firm.id, key_id=key_id,
                                   public_key=k.public_key, version=k.version,
                                   first_seen_at=at))
        else:  # a removed key_id came back: a new key
            row.public_key, row.version, row.status = k.public_key, k.version, "active"
            row.changed_at, row.removed_at = at, None
    for key_id in changes.changed:
        k, row = by_id[key_id], rows[key_id]
        row.public_key, row.version, row.changed_at = k.public_key, k.version, at
    for key_id in changes.removed:
        rows[key_id].status, rows[key_id].removed_at = "removed", at
        rows[key_id].is_head = False
    db.flush()
    # The head mark follows the list exactly (a mark alone is not a new key,
    # so it doesn't count toward the daily limit; the customer's phone still
    # asks before sharing to a different head).
    for row in db.scalars(select(PartnerStaffKey).where(
            PartnerStaffKey.partner_id == firm.id)).all():
        row.is_head = row.status == "active" and row.key_id == head_after
    db.commit()
    record_event(db, None, "partner.staff_keys_updated", {
        "partner_id": firm.id, "added": changes.added, "changed": changes.changed,
        "removed": changes.removed,
        **({"head_before": changes.head[0], "head_after": changes.head[1]}
           if changes.head else {}),
    })
    return changes


def refresh_firm(db: Session, firm: Partner) -> KeyChanges:
    """Fetch and apply one firm's keys. Raises KeyFetchError (audited) if
    anything is wrong; the stored keys are then unchanged."""
    portal = db.get(Partner, firm.parent_id) if firm.parent_id else None
    if portal is None or not portal.key_url:
        raise KeyFetchError("not a firm behind a portal")
    if firm.status != "active" or portal.status != "active":
        raise KeyFetchError("switched off")
    try:
        return apply_keys(db, firm, fetch_keys(portal.key_url, firm.external_id))
    except KeyFetchError as e:
        db.rollback()
        record_event(db, None, "partner.staff_keys_fetch_failed",
                     {"partner_id": firm.id, "reason": str(e)})
        raise


def refresh_firm_by_id(partner_id: str) -> None:
    """For a background task after "keys changed": its own DB session, and
    never raises (a missed fetch is caught by the daily refresh)."""
    from app.core.db import SessionLocal  # noqa: PLC0415

    db = SessionLocal()
    try:
        firm = db.get(Partner, partner_id)
        if firm is not None:
            refresh_firm(db, firm)
    except KeyFetchError as e:
        log.warning("staff keys for %s not fetched: %s", partner_id, e)
    except Exception:  # noqa: BLE001 - background task: log, don't crash
        log.exception("staff key fetch for %s failed", partner_id)
    finally:
        db.close()


def active_keys(db: Session, firm_id: str) -> list[PartnerStaffKey]:
    return list(db.scalars(
        select(PartnerStaffKey).where(
            PartnerStaffKey.partner_id == firm_id, PartnerStaffKey.status == "active",
        ).order_by(PartnerStaffKey.key_id)
    ).all())


# ---------------------------------------------------------------- daily


def refresh_all(db: Session) -> dict[str, list[str]]:
    """Fetch every active firm's keys. Returns firm ids by outcome."""
    result: dict[str, list[str]] = {"changed": [], "unchanged": [], "failed": []}
    portals = db.scalars(select(Partner).where(
        Partner.key_url != "", Partner.parent_id.is_(None), Partner.status == "active",
    )).all()
    for portal in portals:
        firms = db.scalars(select(Partner).where(
            Partner.parent_id == portal.id, Partner.status == "active",
        )).all()
        for firm in firms:
            try:
                changes = refresh_firm(db, firm)
            except KeyFetchError:
                result["failed"].append(firm.id)
            else:
                result["changed" if changes.any else "unchanged"].append(firm.id)
    return result


def daily_digest(db: Session, failed: list[str], at: datetime | None = None) -> str:
    """The last day's new and renamed firms, key changes and failed fetches:
    business names and ids only, never customer data."""
    since = _since(at or now())
    lines: list[str] = []
    new_firms = db.scalars(select(Partner).where(
        Partner.parent_id.is_not(None), Partner.created_at >= since)).all()
    renamed = db.scalars(select(Partner).where(
        Partner.parent_id.is_not(None), Partner.renamed_at >= since)).all()
    keys = db.scalars(select(PartnerStaffKey).where(or_(
        PartnerStaffKey.first_seen_at >= since, PartnerStaffKey.changed_at >= since,
        PartnerStaffKey.removed_at >= since,
    ))).all()
    names = {p.id: f"{p.name} ({p.external_id})" for p in db.scalars(
        select(Partner).where(Partner.parent_id.is_not(None))).all()}
    if new_firms:
        lines.append("New firms:")
        lines += [f"  {names[p.id]} [{p.kind}]" for p in new_firms]
    if renamed:
        lines.append("Renamed firms:")
        lines += [f"  {p.previous_name} -> {names[p.id]}" for p in renamed]
    if keys:
        lines.append("Staff key changes:")
        for k in keys:
            what = ("removed" if k.status == "removed"
                    else "changed" if k.changed_at and k.changed_at >= since else "new")
            head = " (firm head)" if k.is_head else ""
            lines.append(f"  {names.get(k.partner_id, k.partner_id)}: {k.key_id}{head} {what}")
    if failed:
        lines.append("Key fetches that failed (old keys still in use):")
        lines += [f"  {names.get(f, f)}" for f in failed]
    return "\n".join(lines)


def alert_team(subject: str, text: str) -> None:
    """Email the Tijori team (TIJORI_PARTNER_ALERT_EMAIL). Never raises."""
    to = settings.partner_alert_email.strip()
    if not to:
        log.info("partners: no TIJORI_PARTNER_ALERT_EMAIL; '%s' not sent", subject)
        return
    try:
        send_email(to, f"Tijori: {subject}", text)
    except DeliveryError:
        log.warning("partners: alert '%s' could not be sent", subject)
