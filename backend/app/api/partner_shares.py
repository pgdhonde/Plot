"""Customer-to-partner sharing and partner requests (ADR-017 slice 3).

Zero-knowledge as before: the firm creates its own X25519 key pair and
registers only the public key; the Tijori team confirms it with the firm by
hand. The customer's phone decrypts the chosen items and encrypts a fresh
copy to that key, bound to the share (``shr:<share>|fld:<key>``,
``shr:<share>|file:<file>|name`` / ``content``, ``shr:<share>|note``). The
server stores ciphertext only and logs every fetch itself.

Requests: the firm seals item names, the reason and who it's for to the
customer's key (``req:<request>|item:<item>|name``, ``req:<request>|reason``,
``req:<request>|for_person``); the server sees only codes and dates.

Everything here answers 404 while TIJORI_PARTNER_API is off.
"""
from __future__ import annotations

from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.api.attachments import ALLOWED_MIME_TYPES
from app.api.deliveries import (
    _GCM_TAG,
    _b64,
    _connection,
    _decode,
    _reachable_handle,
    get_partner,
    require_slice1,
)
from app.api.deps import get_current_user
from app.core.db import get_db
from app.core.config import get_settings
from app.models import (
    Partner,
    PartnerAccessLog,
    PartnerRequest,
    PartnerShare,
    PartnerShareFile,
    TijoriHandle,
    User,
)
from app.schemas import (
    ATTACHMENT_KINDS,
    AccessLogOut,
    CustomerRequestItemOut,
    CustomerRequestOut,
    CustomerShareOut,
    FirmKeyOut,
    PartnerKeyIn,
    PartnerKeyOut,
    PartnerRequestIn,
    PartnerRequestItemOut,
    PartnerRequestOut,
    PartnerShareFileContentOut,
    PartnerShareFileOut,
    PartnerShareIn,
    PartnerShareOut,
    PartnerShareSummaryOut,
    RequestDeclineIn,
    ShareFileIn,
    ShareRevokeIn,
)
from app.services import category_codes, consent_ledger, partner_firms
from app.services import partner_shares as shares
from app.services.audit import record_event
from app.services.keys import trusted_key
from app.services.partner_inbox import aware, now
from app.services.partners import format_tijori_id
from app.services.push import notify_user

router = APIRouter(dependencies=[Depends(require_slice1)])
settings = get_settings()


def _iso(value) -> str:
    return aware(value).isoformat()


def _key_out(p: Partner) -> PartnerKeyOut:
    return PartnerKeyOut(
        public_key=_b64(p.enc_public_key) if p.enc_public_key else None,
        key_version=p.enc_key_version or 0,
        status=p.enc_key_status or "none",
    )


def _tijori_id_of(db: Session, user_id: str) -> str | None:
    h = db.scalars(select(TijoriHandle).where(
        TijoriHandle.user_id == user_id, TijoriHandle.active
    )).first()
    return format_tijori_id(h.handle) if h else None


def _check_sealed(value: dict, what: str) -> None:
    for part in ("ciphertext", "nonce", "wrapped_dek"):
        _decode(value[part], what)


# =============================================================================
# Partner: the firm key
# =============================================================================


@router.post("/partner/firms/self/disable")
def disable_own_firm(
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> dict:
    """ADR-017 slice 4: the portal switches off the firm named in the
    headers, for good (for example when the firm closes its account)."""
    if partner.parent_id is None:
        raise HTTPException(status_code=400, detail="only a firm behind a portal can be disabled")
    ended = partner_firms.disable_firm(db, partner, by="portal")
    return {"status": "disabled", "shares_ended": ended}


@router.get("/partner/key", response_model=PartnerKeyOut)
def get_firm_key(partner: Partner = Depends(get_partner)) -> PartnerKeyOut:
    return _key_out(partner)


@router.put("/partner/key", response_model=PartnerKeyOut)
def register_firm_key(
    body: PartnerKeyIn,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> PartnerKeyOut:
    """Register the firm's X25519 public key. A new key needs the Tijori
    team's confirmation again before customers can share to it, except on
    staging with TIJORI_PARTNER_KEY_AUTOCONFIRM (refused in production by
    the settings check)."""
    if partner.parent_id is not None:
        # ADR-017 slice 4: a portal firm's staff keys are fetched by Tijori
        # from the portal's key address, never accepted from the API.
        raise HTTPException(
            status_code=409, detail="keys for firms behind a portal are fetched from the portal")
    raw = _decode(body.public_key, "public_key")
    if len(raw) != 32:
        raise HTTPException(status_code=422, detail="public_key must be 32 bytes (X25519)")
    if partner.enc_public_key == raw:
        # The same key again: nothing changes, except that staging confirms
        # a key that is still waiting.
        if settings.partner_key_autoconfirm and partner.enc_key_status != "confirmed":
            _auto_confirm(db, partner)
        return _key_out(partner)
    replaced = partner.enc_public_key is not None
    partner.enc_public_key = raw
    partner.enc_key_version = (partner.enc_key_version or 0) + 1
    partner.enc_key_status = "unconfirmed"
    partner.enc_key_registered_at = now()
    partner.enc_key_confirmed_at = None
    db.commit()
    record_event(db, None, "partner.key_registered",
                 {"partner_id": partner.id, "key_version": partner.enc_key_version,
                  "replaced": replaced})
    if settings.partner_key_autoconfirm:
        _auto_confirm(db, partner)
    return _key_out(partner)


def _auto_confirm(db: Session, partner: Partner) -> None:
    """Staging only: confirm without the Tijori team's check, and say so in
    the audit log."""
    partner.enc_key_status = "confirmed"
    partner.enc_key_confirmed_at = now()
    db.commit()
    record_event(db, None, "partner.key_auto_confirmed",
                 {"partner_id": partner.id, "key_version": partner.enc_key_version,
                  "environment": settings.environment})


# =============================================================================
# Partner: requests
# =============================================================================


def _request_items_out(req: PartnerRequest) -> list[PartnerRequestItemOut]:
    answers = req.answers or {}
    out = []
    for item in req.items or []:
        answer = answers.get(item["id"])
        out.append(PartnerRequestItemOut(
            id=item["id"],
            category_code=item["category_code"],
            subtype_code=item["subtype_code"],
            status="open" if answer is None else ("declined" if answer == "declined" else "shared"),
        ))
    return out


def _request_out(db: Session, req: PartnerRequest) -> PartnerRequestOut:
    return PartnerRequestOut(
        id=req.id,
        tijori_id=_tijori_id_of(db, req.user_id),
        purpose=req.purpose,
        due_date=req.due_date,
        status=req.status,
        items=_request_items_out(req),
        created_at=_iso(req.created_at),
    )


@router.post("/partner/requests", response_model=PartnerRequestOut, status_code=201)
def create_request(
    body: PartnerRequestIn,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> PartnerRequestOut:
    existing = db.get(PartnerRequest, body.id)
    if existing is not None:
        if existing.partner_id != partner.id:
            raise HTTPException(status_code=409, detail="a request with this id already exists")
        return _request_out(db, existing)  # a retry
    if len(body.items) > shares.MAX_REQUEST_ITEMS:
        raise HTTPException(status_code=422, detail="too many items")
    if len({i.id for i in body.items}) != len(body.items):
        raise HTTPException(status_code=422, detail="item ids must be different")
    today = now().date()
    if body.due_date < today or body.due_date > today + timedelta(days=shares.MAX_DUE_DAYS):
        raise HTTPException(status_code=422, detail="due_date must be within the next 90 days")
    items = []
    for item in body.items:
        try:
            category, subtype = category_codes.resolve(item.category_code, item.subtype_code)
        except category_codes.CodeError as e:
            raise HTTPException(status_code=422, detail=str(e)) from None
        if category not in (partner.allowed_categories or []):
            record_event(db, None, "partner.category_denied",
                         {"partner_id": partner.id, "category": category,
                          "category_code": item.category_code})
            raise HTTPException(status_code=403, detail="category not allowed for this partner")
        _check_sealed(item.name.model_dump(), "name")
        items.append({
            "id": item.id, "category_code": item.category_code,
            "subtype_code": item.subtype_code, "category": category, "subtype": subtype,
            "name": item.name.model_dump(),
        })
    for sealed, what in ((body.reason, "reason"), (body.for_person, "for_person")):
        if sealed is not None:
            _check_sealed(sealed.model_dump(), what)

    handle = _reachable_handle(db, partner, body.tijori_id)
    conn = _connection(db, partner.id, handle.user_id)
    if conn is None or conn.status != "active":
        raise HTTPException(status_code=403, detail="the customer has not accepted a connection")
    shares.expire_due(db, user_id=handle.user_id, partner_id=partner.id)
    open_count = db.scalar(select(func.count()).select_from(PartnerRequest).where(
        PartnerRequest.partner_id == partner.id,
        PartnerRequest.user_id == handle.user_id,
        PartnerRequest.status.in_(shares.OPEN_REQUEST),
    )) or 0
    if open_count >= shares.MAX_OPEN_REQUESTS:
        raise HTTPException(status_code=409, detail="too many open requests for this customer")

    req = PartnerRequest(
        id=body.id,
        partner_id=partner.id,
        user_id=handle.user_id,
        purpose=body.purpose,
        items=items,
        answers={},
        reason=body.reason.model_dump() if body.reason else None,
        for_person=body.for_person.model_dump() if body.for_person else None,
        due_date=body.due_date.isoformat(),
        status="open",
    )
    db.add(req)
    db.commit()
    record_event(db, None, "partner.request_created",
                 {"partner_id": partner.id, "request_id": req.id, "user_id": handle.user_id,
                  "purpose": body.purpose, "item_count": len(items)})
    notify_user(db, handle.user_id, "partner_request")
    return _request_out(db, req)


def _partner_request(db: Session, partner: Partner, request_id: str) -> PartnerRequest:
    req = db.get(PartnerRequest, request_id)
    if req is None or req.partner_id != partner.id:
        raise HTTPException(status_code=404, detail="not found")
    return req


@router.get("/partner/requests", response_model=list[PartnerRequestOut])
def list_partner_requests(
    partner: Partner = Depends(get_partner), db: Session = Depends(get_db)
) -> list[PartnerRequestOut]:
    shares.expire_due(db, partner_id=partner.id)
    rows = db.scalars(
        select(PartnerRequest).where(PartnerRequest.partner_id == partner.id)
        .order_by(PartnerRequest.created_at.desc()).limit(200)
    ).all()
    return [_request_out(db, r) for r in rows]


@router.get("/partner/requests/{request_id}", response_model=PartnerRequestOut)
def get_partner_request(
    request_id: str, partner: Partner = Depends(get_partner), db: Session = Depends(get_db)
) -> PartnerRequestOut:
    req = _partner_request(db, partner, request_id)
    shares.expire_due(db, user_id=req.user_id, partner_id=partner.id)
    db.refresh(req)
    return _request_out(db, req)


# =============================================================================
# Partner: shares
# =============================================================================


def _summary(db: Session, s: PartnerShare) -> dict:
    return dict(
        id=s.id,
        tijori_id=_tijori_id_of(db, s.user_id),
        request_id=s.request_id,
        category_code=shares.CATEGORY_CODE_OF.get(s.category),
        purpose=s.purpose,
        field_count=len(s.fields or []),
        file_count=shares.files_received(db, s.id),
        status=s.status,
        created_at=_iso(s.created_at),
        expires_at=_iso(s.expires_at),
    )


def _log(db: Session, s: PartnerShare, action: str, file_id: str | None = None) -> None:
    db.add(PartnerAccessLog(share_id=s.id, partner_id=s.partner_id, user_id=s.user_id,
                            action=action, file_id=file_id))
    db.commit()
    record_event(db, None, f"partner.share_{action}",
                 {"partner_id": s.partner_id, "share_id": s.id, "file_id": file_id})


def _readable_share(db: Session, partner: Partner, share_id: str) -> PartnerShare:
    s = db.get(PartnerShare, share_id)
    # Another firm's share, or one the firm never saw (still uploading, or
    # dropped because its files never arrived), looks missing.
    if s is None or s.partner_id != partner.id or s.status in ("uploading", "abandoned"):
        raise HTTPException(status_code=404, detail="not found")
    if s.status == "active" and aware(s.expires_at) <= now():
        shares.expire_due(db, user_id=s.user_id, partner_id=partner.id)
        db.refresh(s)
    if s.status != "active":
        raise HTTPException(status_code=410, detail=f"share {s.status}")
    return s


@router.get("/partner/shares", response_model=list[PartnerShareSummaryOut])
def list_partner_shares(
    partner: Partner = Depends(get_partner), db: Session = Depends(get_db)
) -> list[PartnerShareSummaryOut]:
    shares.expire_due(db, partner_id=partner.id)
    rows = db.scalars(
        select(PartnerShare).where(
            PartnerShare.partner_id == partner.id, PartnerShare.status != "uploading"
        ).order_by(PartnerShare.created_at.desc()).limit(200)
    ).all()
    return [PartnerShareSummaryOut(**_summary(db, s)) for s in rows]


@router.get("/partner/shares/{share_id}", response_model=PartnerShareOut)
def get_partner_share(
    share_id: str, partner: Partner = Depends(get_partner), db: Session = Depends(get_db)
) -> PartnerShareOut:
    """The share's fields and file list. Logged in the customer's access
    log."""
    s = _readable_share(db, partner, share_id)
    key = trusted_key(db, s.user_id)
    if key is None:
        raise HTTPException(status_code=410, detail="share revoked")
    files = db.scalars(
        select(PartnerShareFile).where(PartnerShareFile.share_id == s.id)
        .order_by(PartnerShareFile.created_at)
    ).all()
    out = PartnerShareOut(
        **_summary(db, s),
        customer_public_key=_b64(key.public_key),
        customer_key_version=key.version,
        firm_key_version=s.firm_key_version,
        fields=list(s.fields or []),
        files=[
            PartnerShareFileOut(
                id=f.id, kind=f.kind, mime_type=f.mime_type, size_bytes=f.size_bytes,
                name={"ciphertext": _b64(f.name_ciphertext), "nonce": _b64(f.name_nonce),
                      "wrapped_dek": _b64(f.name_wrapped_dek)},
            )
            for f in files
        ],
        note=s.note,
    )
    _log(db, s, "opened")
    return out


@router.get("/partner/shares/{share_id}/files/{file_id}",
            response_model=PartnerShareFileContentOut)
def download_partner_share_file(
    share_id: str, file_id: str,
    partner: Partner = Depends(get_partner), db: Session = Depends(get_db),
) -> PartnerShareFileContentOut:
    s = _readable_share(db, partner, share_id)
    f = db.get(PartnerShareFile, file_id)
    if f is None or f.share_id != s.id:
        raise HTTPException(status_code=404, detail="not found")
    out = PartnerShareFileContentOut(
        id=f.id,
        content={"ciphertext": _b64(f.content_ciphertext), "nonce": _b64(f.content_nonce),
                 "wrapped_dek": _b64(f.content_wrapped_dek)},
    )
    _log(db, s, "file_downloaded", f.id)
    return out


# =============================================================================
# Customer: the firm key
# =============================================================================


def _connected_partner(db: Session, user: User, partner_id: str) -> Partner:
    """A firm this customer has an accepted connection with."""
    partner = db.get(Partner, partner_id)
    conn = _connection(db, partner_id, user.id) if partner else None
    if partner is None or conn is None:
        raise HTTPException(status_code=404, detail="not found")
    if partner.status != "active" or conn.status != "active":
        raise HTTPException(status_code=403, detail="not connected with this partner")
    return partner


@router.get("/partners/{partner_id}/key", response_model=FirmKeyOut)
def get_partner_key_for_customer(
    partner_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> FirmKeyOut:
    """The firm's key, for the phone to pin. Sharing needs status
    "confirmed"."""
    partner = _connected_partner(db, user, partner_id)
    return FirmKeyOut(partner_id=partner.id, **_key_out(partner).model_dump())


# =============================================================================
# Customer: sharing
# =============================================================================


def _customer_share_out(db: Session, s: PartnerShare) -> CustomerShareOut:
    partner = db.get(Partner, s.partner_id)
    log = db.scalars(
        select(PartnerAccessLog).where(PartnerAccessLog.share_id == s.id)
        .order_by(PartnerAccessLog.at.desc()).limit(100)
    ).all()
    return CustomerShareOut(
        id=s.id,
        partner_id=s.partner_id,
        partner_name=partner.name if partner else "Unknown partner",
        category=s.category,
        purpose=s.purpose,
        access_days=s.access_days,
        request_id=s.request_id,
        field_count=len(s.fields or []),
        files_expected=s.files_expected or 0,
        files_received=shares.files_received(db, s.id),
        status=s.status,
        created_at=_iso(s.created_at),
        expires_at=_iso(s.expires_at),
        ended_at=_iso(s.ended_at) if s.ended_at else None,
        access_log=[AccessLogOut(action=e.action, file_id=e.file_id, at=_iso(e.at)) for e in log],
    )


@router.post("/me/partner-shares", response_model=CustomerShareOut, status_code=201)
def create_share(
    body: PartnerShareIn,
    request: Request,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CustomerShareOut:
    existing = db.get(PartnerShare, body.id)
    if existing is not None:
        if existing.user_id != user.id:
            raise HTTPException(status_code=409, detail="a share with this id already exists")
        return _customer_share_out(db, existing)  # a retry
    partner = _connected_partner(db, user, body.partner_id)
    # The phone encrypted to the key it pinned; refuse if that's not the
    # firm's current, confirmed key.
    if partner.enc_key_status != "confirmed" or partner.enc_public_key is None:
        raise HTTPException(status_code=409, detail="this partner can't receive shares yet")
    pinned = _decode(body.firm_public_key, "firm_public_key")
    if pinned != partner.enc_public_key or body.firm_key_version != partner.enc_key_version:
        record_event(db, user.id, "partner.share_key_mismatch",
                     {"partner_id": partner.id, "key_version": body.firm_key_version})
        raise HTTPException(status_code=409, detail="the partner's key changed")
    if body.category not in (partner.allowed_categories or []):
        raise HTTPException(status_code=403, detail="category not allowed for this partner")
    if len(body.fields) > shares.MAX_SHARE_FIELDS:
        raise HTTPException(status_code=422, detail="too many fields")
    if body.files_expected > shares.MAX_SHARE_FILES:
        raise HTTPException(status_code=422, detail="too many files")
    if not body.fields and body.files_expected == 0:
        raise HTTPException(status_code=422, detail="share at least one field or file")
    if len({f.field_key for f in body.fields}) != len(body.fields):
        raise HTTPException(status_code=422, detail="field keys must be different")
    for f in body.fields:
        _check_sealed(f.model_dump(), "fields")
    if body.note is not None:
        _check_sealed(body.note.model_dump(), "note")

    if body.request_id is not None:
        req = db.get(PartnerRequest, body.request_id)
        if req is None or req.user_id != user.id or req.partner_id != partner.id:
            raise HTTPException(status_code=404, detail="request not found")
        shares.expire_due(db, user_id=user.id, partner_id=partner.id)
        db.refresh(req)
        if req.status not in shares.OPEN_REQUEST:
            raise HTTPException(status_code=409, detail=f"request is {req.status}")
        known = {i["id"] for i in req.items or []}
        wanted = set(body.request_item_ids)
        if not wanted or not wanted <= known:
            raise HTTPException(status_code=422, detail="unknown request items")
        if wanted & set((req.answers or {}).keys()):
            raise HTTPException(status_code=409, detail="some items were already answered")
    elif body.request_item_ids:
        raise HTTPException(status_code=422, detail="request_item_ids need a request_id")

    share = PartnerShare(
        id=body.id,
        partner_id=partner.id,
        user_id=user.id,
        request_id=body.request_id,
        request_item_ids=list(body.request_item_ids),
        category=body.category,
        purpose=body.purpose,
        access_days=body.access_days,
        firm_key_version=partner.enc_key_version,
        notice_version=body.notice_version,
        fields=[f.model_dump() for f in body.fields],
        note=body.note.model_dump() if body.note else None,
        files_expected=body.files_expected,
        status="uploading",
        expires_at=now() + timedelta(days=body.access_days),
    )
    db.add(share)
    db.flush()
    # The share and its consent row are saved together.
    consent_ledger.partner_share_event(
        db, user_id=user.id, email=user.email, share_id=share.id, category=body.category,
        action="granted", affirmative_action="tapped_share",
        notice_version=body.notice_version, notice_hash=body.notice_hash, request=request,
    )
    if body.files_expected == 0:
        shares.activate(db, share)
    db.commit()
    record_event(db, user.id, "partner.share_created",
                 {"share_id": share.id, "partner_id": partner.id, "category": body.category,
                  "purpose": body.purpose, "access_days": body.access_days,
                  "field_count": len(body.fields), "files_expected": body.files_expected,
                  "request_id": body.request_id})
    return _customer_share_out(db, share)


def _own_share(db: Session, user: User, share_id: str) -> PartnerShare:
    s = db.get(PartnerShare, share_id)
    if s is None or s.user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    return s


@router.post("/me/partner-shares/{share_id}/files", response_model=CustomerShareOut,
             status_code=201)
def add_share_file(
    share_id: str,
    body: ShareFileIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CustomerShareOut:
    s = _own_share(db, user, share_id)
    same = db.get(PartnerShareFile, body.id)
    if same is not None:
        if same.share_id != s.id:
            raise HTTPException(status_code=409, detail="a file with this id already exists")
        return _customer_share_out(db, s)  # a retry
    if s.status != "uploading":
        raise HTTPException(status_code=409, detail=f"share is {s.status}")
    if shares.files_received(db, s.id) >= (s.files_expected or 0):
        raise HTTPException(status_code=409, detail="all files already received")
    if body.kind not in ATTACHMENT_KINDS:
        raise HTTPException(status_code=422, detail="unknown attachment kind")
    if body.mime_type not in ALLOWED_MIME_TYPES:
        raise HTTPException(status_code=415, detail="file type not allowed")
    content = _decode(body.content.ciphertext, "content")
    if len(content) > settings.attachment_max_bytes + _GCM_TAG:
        raise HTTPException(status_code=413, detail="file too large")
    if len(content) != body.size_bytes + _GCM_TAG:
        raise HTTPException(status_code=422, detail="size does not match content")
    name = _decode(body.name.ciphertext, "name")
    if len(name) > 1024:
        raise HTTPException(status_code=422, detail="file name too long")
    db.add(PartnerShareFile(
        id=body.id,
        share_id=s.id,
        kind=body.kind,
        mime_type=body.mime_type,
        size_bytes=body.size_bytes,
        name_ciphertext=name,
        name_nonce=_decode(body.name.nonce, "nonce"),
        name_wrapped_dek=_decode(body.name.wrapped_dek, "wrapped_dek"),
        content_ciphertext=content,
        content_nonce=_decode(body.content.nonce, "nonce"),
        content_wrapped_dek=_decode(body.content.wrapped_dek, "wrapped_dek"),
    ))
    db.flush()
    complete = shares.files_received(db, s.id) >= (s.files_expected or 0)
    if complete:
        shares.activate(db, s)
    db.commit()
    record_event(db, user.id, "partner.share_file_added",
                 {"share_id": s.id, "file_id": body.id, "size_bytes": body.size_bytes,
                  "complete": complete})
    return _customer_share_out(db, s)


@router.get("/me/partner-shares", response_model=list[CustomerShareOut])
def list_my_shares(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[CustomerShareOut]:
    shares.expire_due(db, user_id=user.id)
    rows = db.scalars(
        select(PartnerShare).where(PartnerShare.user_id == user.id)
        .order_by(PartnerShare.created_at.desc())
    ).all()
    return [_customer_share_out(db, s) for s in rows]


@router.post("/me/partner-shares/{share_id}/revoke", response_model=CustomerShareOut)
def revoke_share(
    share_id: str,
    body: ShareRevokeIn,
    request: Request,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CustomerShareOut:
    s = _own_share(db, user, share_id)
    if s.status not in shares.LIVE_SHARE:
        raise HTTPException(status_code=409, detail=f"share is {s.status}")
    consent_ledger.partner_share_event(
        db, user_id=user.id, email=user.email, share_id=s.id, category=s.category,
        action="withdrawn", affirmative_action="tapped_revoke",
        notice_version=body.notice_version, notice_hash=body.notice_hash, request=request,
    )
    shares.erase_share(db, s, "revoked")
    db.commit()
    record_event(db, user.id, "partner.share_revoked",
                 {"share_id": s.id, "partner_id": s.partner_id})
    return _customer_share_out(db, s)


# =============================================================================
# Customer: requests
# =============================================================================


def _customer_request_out(db: Session, req: PartnerRequest) -> CustomerRequestOut:
    partner = db.get(Partner, req.partner_id)
    status_of = {i.id: i.status for i in _request_items_out(req)}
    return CustomerRequestOut(
        id=req.id,
        partner_id=req.partner_id,
        partner_name=partner.name if partner else "Unknown partner",
        partner_kind=partner.kind if partner else "",
        purpose=req.purpose,
        due_date=req.due_date,
        status=req.status,
        items=[
            CustomerRequestItemOut(
                id=i["id"], category_code=i["category_code"], subtype_code=i["subtype_code"],
                category=i["category"], subtype=i["subtype"], name=i["name"],
                status=status_of[i["id"]],
            )
            for i in req.items or []
        ],
        reason=req.reason,
        for_person=req.for_person,
        created_at=_iso(req.created_at),
    )


@router.get("/me/partner-requests", response_model=list[CustomerRequestOut])
def list_my_requests(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[CustomerRequestOut]:
    shares.expire_due(db, user_id=user.id)
    rows = db.scalars(
        select(PartnerRequest).where(PartnerRequest.user_id == user.id)
        .order_by(PartnerRequest.created_at.desc())
    ).all()
    return [_customer_request_out(db, r) for r in rows]


@router.post("/me/partner-requests/{request_id}/decline", response_model=CustomerRequestOut)
def decline_request(
    request_id: str,
    body: RequestDeclineIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CustomerRequestOut:
    req = db.get(PartnerRequest, request_id)
    if req is None or req.user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    shares.expire_due(db, user_id=user.id, partner_id=req.partner_id)
    db.refresh(req)
    if req.status not in shares.OPEN_REQUEST:
        raise HTTPException(status_code=409, detail=f"request is {req.status}")
    known = [i["id"] for i in req.items or []]
    item_ids = body.item_ids or [i for i in known if i not in (req.answers or {})]
    if not set(item_ids) <= set(known):
        raise HTTPException(status_code=422, detail="unknown request items")
    shares.set_answers(req, item_ids, "declined")
    db.commit()
    record_event(db, user.id, "partner.request_declined",
                 {"request_id": req.id, "partner_id": req.partner_id,
                  "items": len(item_ids), "status": req.status})
    return _customer_request_out(db, req)

