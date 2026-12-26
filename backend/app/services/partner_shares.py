"""Customer-to-partner sharing and partner requests (ADR-017 slice 3).

A share is a snapshot the customer's phone encrypted to the firm's
confirmed key. It lives for its access period (7, 30 or 90 days) or until
the customer revokes it; then its encrypted items are erased and only the
share row and the access log stay, as history, for 12 months.

A request is a firm asking a customer for documents. It stays open until
every item is shared or declined, or until 30 days after its due date.

``run_upkeep`` is part of the daily ``partner-upkeep``.
"""
from __future__ import annotations

from datetime import date, datetime, timedelta

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import (
    Partner,
    PartnerAccessLog,
    PartnerDelivery,
    PartnerRequest,
    PartnerShare,
    PartnerShareFile,
)
from app.services import stream_files
from app.services.audit import record_event
from app.services.category_codes import CODES
from app.services.partner_inbox import WAITING, aware, erase, now

# Limits (ADR-017 slice 3).
MAX_SHARE_FIELDS = 40
MAX_SHARE_FILES = 10
MAX_REQUEST_ITEMS = 20
MAX_OPEN_REQUESTS = 5  # per firm per customer
MAX_DUE_DAYS = 90
REQUEST_EXPIRES_AFTER_DUE = timedelta(days=30)
# A share whose files never all arrived is dropped after this long.
UPLOAD_ABANDONED_AFTER = timedelta(hours=24)

OPEN_REQUEST = ("open", "partly_answered")
LIVE_SHARE = ("uploading", "active")

# App category id -> its 4-digit code, for partners (ADR-021).
CATEGORY_CODE_OF: dict[str, str] = {cat: code for code, (cat, _subs) in CODES.items()}


def erase_share(db: Session, share: PartnerShare, new_status: str) -> None:
    """End [share] and erase its encrypted items. Does not commit."""
    share.status = new_status
    share.ended_at = now()
    share.fields = []
    share.note = None
    stream_files.delete_share_files(db, [share.id])


def files_received(db: Session, share_id: str) -> int:
    """Files fully arrived (a chunked one counts once every chunk has)."""
    return len(db.scalars(
        select(PartnerShareFile.id).where(PartnerShareFile.share_id == share_id,
                                          PartnerShareFile.complete.is_(True))
    ).all())


def files_started(db: Session, share_id: str) -> int:
    """Files in the share, finished or still arriving in chunks."""
    return len(db.scalars(
        select(PartnerShareFile.id).where(PartnerShareFile.share_id == share_id)
    ).all())


def bytes_in_share(db: Session, share_id: str) -> int:
    """Declared size of every file in the share, finished or not."""
    return sum(db.scalars(
        select(PartnerShareFile.size_bytes).where(PartnerShareFile.share_id == share_id)
    ).all())


def max_share_bytes() -> int:
    """ADR-023 Addendum A2: all files of one share together."""
    return get_settings().share_max_mb * 1024 * 1024


WHOLE_V1 = "whole-v1"
STREAM_V1 = "stream-v1"


def file_formats(db: Session, partner: Partner) -> list[str]:
    """What the firm's software reads (ADR-023 Addendum A1): its own list,
    else, for a firm behind a portal, the portal's; whole files only when
    neither declared anything."""
    formats = list(partner.file_formats or [])
    if not formats and partner.parent_id:
        portal = db.get(Partner, partner.parent_id)
        formats = list(portal.file_formats or []) if portal else []
    return formats or [WHOLE_V1]


def request_status(req: PartnerRequest) -> str:
    """open, partly_answered, answered or declined, from the answers."""
    item_ids = [i["id"] for i in req.items or []]
    answers = req.answers or {}
    done = [i for i in item_ids if i in answers]
    if not done:
        return "open"
    if len(done) < len(item_ids):
        return "partly_answered"
    if any(answers[i] != "declined" for i in item_ids):
        return "answered"
    return "declined"


def set_answers(req: PartnerRequest, item_ids: list[str], answer: str) -> None:
    """Record [answer] ("declined" or a share id) for open items. Does not
    commit."""
    answers = dict(req.answers or {})
    for item_id in item_ids:
        answers.setdefault(item_id, answer)
    req.answers = answers
    req.status = request_status(req)
    if req.status not in OPEN_REQUEST:
        req.decided_at = now()


def request_expires_at(req: PartnerRequest) -> datetime:
    due = date.fromisoformat(req.due_date)
    start = datetime(due.year, due.month, due.day, tzinfo=now().tzinfo)
    return start + timedelta(days=1) + REQUEST_EXPIRES_AFTER_DUE


def activate(db: Session, share: PartnerShare) -> None:
    """All files arrived: the firm can see the share, and the request items
    it answers count as shared. Does not commit."""
    share.status = "active"
    if share.request_id:
        req = db.get(PartnerRequest, share.request_id)
        if req is not None and req.status in OPEN_REQUEST:
            set_answers(req, list(share.request_item_ids or []), share.id)


def end_for_connection(db: Session, partner_id: str, user_id: str) -> tuple[int, int]:
    """The connection ended (disconnect or block): live shares are erased
    and open requests withdrawn. Returns (shares, requests). Does not
    commit."""
    shares = db.scalars(select(PartnerShare).where(
        PartnerShare.partner_id == partner_id,
        PartnerShare.user_id == user_id,
        PartnerShare.status.in_(LIVE_SHARE),
    )).all()
    for s in shares:
        erase_share(db, s, "revoked")
    requests = db.scalars(select(PartnerRequest).where(
        PartnerRequest.partner_id == partner_id,
        PartnerRequest.user_id == user_id,
        PartnerRequest.status.in_(OPEN_REQUEST),
    )).all()
    for r in requests:
        r.status = "withdrawn"
        r.decided_at = now()
    return len(shares), len(requests)


def end_for_partner(db: Session, partner_id: str) -> int:
    """The firm was revoked (by the Tijori team or its portal): its live
    shares are erased, its open requests withdrawn, and what it left waiting
    in customers' inboxes is erased with any chunks (ADR-023 Addendum B7).
    Returns shares erased. Does not commit."""
    for d in db.scalars(select(PartnerDelivery).where(
        PartnerDelivery.partner_id == partner_id, PartnerDelivery.status.in_(WAITING),
    )).all():
        erase(db, d, "withdrawn")
    shares = db.scalars(select(PartnerShare).where(
        PartnerShare.partner_id == partner_id, PartnerShare.status.in_(LIVE_SHARE),
    )).all()
    for s in shares:
        erase_share(db, s, "revoked")
    for r in db.scalars(select(PartnerRequest).where(
        PartnerRequest.partner_id == partner_id, PartnerRequest.status.in_(OPEN_REQUEST),
    )).all():
        r.status = "withdrawn"
        r.decided_at = now()
    return len(shares)


def expire_due(db: Session, at: datetime | None = None, user_id: str | None = None,
               partner_id: str | None = None) -> dict[str, int]:
    """End shares past their access period, drop uploads that never
    finished, and expire requests past their due date + 30 days. Narrowed
    to one customer or firm when given. Commits if anything changed."""
    at = at or now()
    q = select(PartnerShare).where(PartnerShare.status.in_(LIVE_SHARE))
    rq = select(PartnerRequest).where(PartnerRequest.status.in_(OPEN_REQUEST))
    if user_id is not None:
        q = q.where(PartnerShare.user_id == user_id)
        rq = rq.where(PartnerRequest.user_id == user_id)
    if partner_id is not None:
        q = q.where(PartnerShare.partner_id == partner_id)
        rq = rq.where(PartnerRequest.partner_id == partner_id)
    expired, abandoned = [], []
    for s in db.scalars(q).all():
        if s.status == "active" and aware(s.expires_at) <= at:
            erase_share(db, s, "expired")
            expired.append(s)
        elif s.status == "uploading" and aware(s.created_at) + UPLOAD_ABANDONED_AFTER <= at:
            erase_share(db, s, "abandoned")
            abandoned.append(s)
    old_requests = [r for r in db.scalars(rq).all() if request_expires_at(r) <= at]
    for r in old_requests:
        r.status = "expired"
        r.decided_at = at
    if expired or abandoned or old_requests:
        db.commit()
        for s in expired:
            record_event(db, None, "partner.share_expired",
                         {"share_id": s.id, "partner_id": s.partner_id, "user_id": s.user_id})
        for s in abandoned:
            record_event(db, None, "partner.share_abandoned",
                         {"share_id": s.id, "partner_id": s.partner_id, "user_id": s.user_id})
        for r in old_requests:
            record_event(db, None, "partner.request_expired",
                         {"request_id": r.id, "partner_id": r.partner_id, "user_id": r.user_id})
    return {"expired": len(expired), "abandoned": len(abandoned),
            "requests_expired": len(old_requests)}


def purge_history(db: Session, at: datetime | None = None) -> int:
    """Remove ended shares (with their access log) and closed requests
    older than the history period (12 months). Commits."""
    at = at or now()
    cutoff = at - timedelta(days=get_settings().delivery_history_days)
    old_shares = db.scalars(select(PartnerShare).where(
        PartnerShare.status.not_in(LIVE_SHARE), PartnerShare.created_at < cutoff,
    )).all()
    old_requests = db.scalars(select(PartnerRequest).where(
        PartnerRequest.status.not_in(OPEN_REQUEST), PartnerRequest.created_at < cutoff,
    )).all()
    for s in old_shares:
        db.execute(delete(PartnerAccessLog).where(PartnerAccessLog.share_id == s.id))
        stream_files.delete_share_files(db, [s.id])
        db.delete(s)
    db.flush()
    still_linked = set(db.scalars(
        select(PartnerShare.request_id).where(PartnerShare.request_id.is_not(None))
    ).all())
    removed_requests = 0
    for r in old_requests:
        if r.id not in still_linked:
            db.delete(r)
            removed_requests += 1
    if old_shares or removed_requests:
        db.commit()
        record_event(db, None, "partner.share_history_purged",
                     {"shares": len(old_shares), "requests": removed_requests})
    return len(old_shares) + removed_requests


def on_account_deleted(db: Session, user_id: str) -> None:
    """Everything the customer shared or was asked for. Does not commit."""
    share_ids = select(PartnerShare.id).where(PartnerShare.user_id == user_id)
    db.execute(delete(PartnerAccessLog).where(PartnerAccessLog.share_id.in_(share_ids)))
    stream_files.delete_share_files(db, share_ids)
    db.execute(delete(PartnerShare).where(PartnerShare.user_id == user_id))
    db.execute(delete(PartnerRequest).where(PartnerRequest.user_id == user_id))


def run_upkeep(db: Session, at: datetime | None = None) -> dict[str, int]:
    result = expire_due(db, at=at)
    result["share_history_purged"] = purge_history(db, at=at)
    return result
