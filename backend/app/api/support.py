"""Messages and rights requests to Tijori (ADR-017 slice 2).

Behind TIJORI_SUPPORT: while it is off every route here answers 404. Each
customer sees only their own threads and requests (others look missing).
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deliveries import _partner_known_to, aware
from app.api.deps import get_current_user
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import Partner, RightsRequest, SupportMessage, SupportThread, User
from app.schemas import (
    RightsRequestIn,
    RightsRequestOut,
    SupportMessageIn,
    SupportMessageOut,
    SupportThreadIn,
    SupportThreadOut,
)
from app.services import support

router = APIRouter()


def require_support() -> None:
    if not support.enabled():
        raise HTTPException(status_code=404, detail="Not Found")


def _thread_out(db: Session, t: SupportThread, with_messages: bool) -> SupportThreadOut:
    partner = db.get(Partner, t.partner_id) if t.partner_id else None
    messages = []
    if with_messages:
        messages = [
            SupportMessageOut(
                sender=m.sender, body=m.body, created_at=aware(m.created_at).isoformat()
            )
            for m in db.scalars(
                select(SupportMessage)
                .where(SupportMessage.thread_id == t.id)
                .order_by(SupportMessage.created_at)
            ).all()
        ]
    return SupportThreadOut(
        id=t.id,
        reference=t.reference,
        kind=t.kind,
        subject=t.subject,
        partner_id=t.partner_id,
        partner_name=partner.name if partner else None,
        status=t.status,
        created_at=aware(t.created_at).isoformat(),
        updated_at=aware(t.updated_at).isoformat(),
        messages=messages,
    )


def _own_thread(db: Session, user: User, thread_id: str) -> SupportThread:
    t = db.get(SupportThread, thread_id)
    if t is None or t.user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    return t


@router.get(
    "/support/threads", response_model=list[SupportThreadOut],
    dependencies=[Depends(require_support)],
)
def list_threads(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[SupportThreadOut]:
    rows = db.scalars(
        select(SupportThread)
        .where(SupportThread.user_id == user.id)
        .order_by(SupportThread.updated_at.desc())
        .limit(200)
    ).all()
    return [_thread_out(db, t, with_messages=False) for t in rows]


@router.post(
    "/support/threads", response_model=SupportThreadOut, status_code=201,
    dependencies=[Depends(require_support)],
)
def create_thread(
    body: SupportThreadIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SupportThreadOut:
    if support.threads_today(db, user.id) >= get_settings().support_threads_per_day:
        raise HTTPException(
            status_code=429, detail="You've sent the most messages allowed today. Try tomorrow."
        )
    partner_id = None
    if body.kind == "partner" and body.partner_id:
        # Only a firm this customer has dealt with (no probing which exist).
        if db.get(Partner, body.partner_id) is None or not _partner_known_to(
            db, user, body.partner_id
        ):
            raise HTTPException(status_code=404, detail="not found")
        partner_id = body.partner_id
    t = support.open_thread(
        db, user_id=user.id, email=user.email, kind=body.kind, subject=body.subject,
        body=body.body, partner_id=partner_id,
    )
    return _thread_out(db, t, with_messages=True)


@router.get(
    "/support/threads/{thread_id}", response_model=SupportThreadOut,
    dependencies=[Depends(require_support)],
)
def get_thread(
    thread_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> SupportThreadOut:
    return _thread_out(db, _own_thread(db, user, thread_id), with_messages=True)


@router.post(
    "/support/threads/{thread_id}/messages", response_model=SupportThreadOut, status_code=201,
    dependencies=[Depends(require_support)],
)
def reply_to_thread(
    thread_id: str,
    body: SupportMessageIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SupportThreadOut:
    t = _own_thread(db, user, thread_id)
    if t.status == "resolved":
        raise HTTPException(
            status_code=409, detail="This conversation is closed. Start a new message."
        )
    limiter.hit(f"support-reply:{user.id}", 30)
    support.customer_reply(db, t, body.body)
    return _thread_out(db, t, with_messages=True)


def _rights_out(r: RightsRequest) -> RightsRequestOut:
    return RightsRequestOut(
        id=r.id,
        reference=r.reference,
        right=r.right,
        details=r.details,
        status=r.status,
        response=r.response,
        created_at=aware(r.created_at).isoformat(),
        updated_at=aware(r.updated_at).isoformat(),
    )


@router.get(
    "/support/rights", response_model=list[RightsRequestOut],
    dependencies=[Depends(require_support)],
)
def list_rights_requests(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[RightsRequestOut]:
    rows = db.scalars(
        select(RightsRequest)
        .where(RightsRequest.user_id == user.id)
        .order_by(RightsRequest.created_at.desc())
        .limit(200)
    ).all()
    return [_rights_out(r) for r in rows]


@router.post(
    "/support/rights", response_model=RightsRequestOut, status_code=201,
    dependencies=[Depends(require_support)],
)
def create_rights_request(
    body: RightsRequestIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RightsRequestOut:
    if support.rights_today(db, user.id) >= get_settings().support_threads_per_day:
        raise HTTPException(
            status_code=429, detail="You've sent the most requests allowed today. Try tomorrow."
        )
    r = support.open_rights_request(
        db, user_id=user.id, email=user.email, right=body.right, details=body.details
    )
    return _rights_out(r)
