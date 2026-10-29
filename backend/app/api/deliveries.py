"""Vendor document delivery into a user's Tijori inbox.

Flow (zero-knowledge end to end):

1. The user opts in by creating a Tijori ID and gives it to the vendor
   (e.g. a builder at flat handover) instead of an email address.
2. The vendor, authenticated with its partner API key, fetches the user's
   account public key for that Tijori ID.
3. The vendor seals each field on its side (X25519 + HKDF + AES-256-GCM, same
   envelope as the app) and posts it. The server stores ciphertext only.
4. The user reviews the item in the inbox, then accepts it into a family
   (it becomes a normal record) or rejects it. Either way the inbox copy of
   the ciphertext is erased.

Every step is written to the hash-chained audit log, without content.
"""
from __future__ import annotations

import base64
import binascii
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, Header, HTTPException, Request, Response, status
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.api.records import _owner_key, _serialize, insert_encrypted_fields
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    Partner,
    PartnerDelivery,
    Record,
    TijoriHandle,
    User,
    UserKey,
)
from app.schemas import (
    DeliveryIn,
    DeliveryReceipt,
    InboxAcceptIn,
    InboxItemOut,
    RecipientKeyOut,
    RecordOut,
    SealedField,
    TijoriIdOut,
)
from app.services.audit import record_event
from app.services.push import notify_user
from app.services.authz import require_membership
from app.services.categories import CATEGORY_IDS
from app.services.keys import trusted_key
from app.services.partners import (
    authenticate_partner,
    format_tijori_id,
    new_tijori_id,
    normalize_tijori_id,
)

router = APIRouter()
settings = get_settings()


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(value: datetime) -> datetime:
    # A datetime without a time zone is UTC (safety net).
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


# =============================================================================
# Partner-facing
# =============================================================================


def get_partner(
    request: Request,
    x_tijori_partner_key: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> Partner:
    client_ip = request.client.host if request.client else "unknown"
    # Throttle by IP before touching the DB so key guessing is expensive.
    limiter.hit(f"partner-ip:{client_ip}", settings.partner_rate_limit_per_minute * 2)
    partner, prefix = authenticate_partner(db, x_tijori_partner_key)
    if partner is None:
        record_event(db, None, "partner.auth_failed", {"key_prefix": prefix, "ip": client_ip})
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="invalid partner key")
    limiter.hit(f"partner:{partner.id}", settings.partner_rate_limit_per_minute)
    return partner


def _active_handle(db: Session, tijori_id: str) -> TijoriHandle | None:
    return db.scalars(
        select(TijoriHandle).where(
            TijoriHandle.handle == normalize_tijori_id(tijori_id),
            TijoriHandle.active,
        )
    ).first()


def _active_key(db: Session, user_id: str) -> UserKey | None:
    # Only the key fixed at crypto setup (ADR-005 F1).
    return trusted_key(db, user_id)


@router.get("/partner/recipients/{tijori_id}/key", response_model=RecipientKeyOut)
def partner_recipient_key(
    tijori_id: str,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> RecipientKeyOut:
    """Public key to seal a delivery to. Reveals nothing else about the user."""
    handle = _active_handle(db, tijori_id)
    key = _active_key(db, handle.user_id) if handle else None
    record_event(
        db,
        None,
        "partner.recipient_lookup",
        {"partner_id": partner.id, "found": key is not None},
    )
    if key is None:
        raise HTTPException(status_code=404, detail="unknown tijori id")
    return RecipientKeyOut(
        tijori_id=format_tijori_id(handle.handle),
        public_key=base64.b64encode(key.public_key).decode(),
        key_version=key.version,
    )


def _check_base64(field: SealedField) -> None:
    try:
        for value in (field.ciphertext, field.nonce, field.wrapped_dek):
            base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(
            status_code=422, detail="fields must be base64 encoded"
        ) from None


@router.post("/partner/deliveries", response_model=DeliveryReceipt, status_code=201)
def partner_deliver(
    body: DeliveryIn,
    request: Request,
    idempotency_key: str = Header(min_length=8, max_length=128),
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> DeliveryReceipt:
    content_length = int(request.headers.get("content-length") or 0)
    if content_length > settings.partner_max_payload_bytes:
        raise HTTPException(status_code=413, detail="payload too large")
    if len(body.fields) > settings.partner_max_fields:
        raise HTTPException(status_code=422, detail="too many fields")
    if body.category not in CATEGORY_IDS:
        raise HTTPException(status_code=422, detail="unknown category")
    if body.category not in (partner.allowed_categories or []):
        record_event(
            db,
            None,
            "partner.category_denied",
            {"partner_id": partner.id, "category": body.category},
        )
        raise HTTPException(status_code=403, detail="category not allowed for this partner")
    for field in body.fields:
        _check_base64(field)

    # Retries with the same key return the original delivery, not a duplicate.
    existing = db.scalars(
        select(PartnerDelivery).where(
            PartnerDelivery.partner_id == partner.id,
            PartnerDelivery.idempotency_key == idempotency_key,
        )
    ).first()
    if existing is not None:
        return DeliveryReceipt(id=existing.id, status=existing.status)

    handle = _active_handle(db, body.tijori_id)
    if handle is None:
        raise HTTPException(status_code=404, detail="unknown tijori id")

    delivery = PartnerDelivery(
        partner_id=partner.id,
        recipient_user_id=handle.user_id,
        idempotency_key=idempotency_key,
        category=body.category,
        subtype_meta=body.subtype_meta,
        title_meta=body.title_meta,
        fields=[f.model_dump() for f in body.fields],
        expires_at=_now() + timedelta(days=settings.delivery_ttl_days),
    )
    db.add(delivery)
    db.commit()
    record_event(
        db,
        None,
        "partner.delivery_created",
        {
            "partner_id": partner.id,
            "delivery_id": delivery.id,
            "recipient_user_id": handle.user_id,
            "category": body.category,
            "field_count": len(body.fields),
        },
    )
    notify_user(db, handle.user_id, "delivery")
    return DeliveryReceipt(id=delivery.id, status=delivery.status)


# =============================================================================
# User-facing: Tijori ID
# =============================================================================


def _current_handle(db: Session, user: User) -> TijoriHandle | None:
    return db.scalars(
        select(TijoriHandle).where(TijoriHandle.user_id == user.id, TijoriHandle.active)
    ).first()


def _deactivate(db: Session, user: User) -> None:
    for h in db.scalars(
        select(TijoriHandle).where(TijoriHandle.user_id == user.id, TijoriHandle.active)
    ).all():
        h.active = False
        h.revoked_at = _now()


@router.get("/me/tijori-id", response_model=TijoriIdOut)
def get_tijori_id(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> TijoriIdOut:
    handle = _current_handle(db, user)
    return TijoriIdOut(tijori_id=format_tijori_id(handle.handle) if handle else None)


@router.post("/me/tijori-id", response_model=TijoriIdOut)
def rotate_tijori_id(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> TijoriIdOut:
    """Create a Tijori ID, or replace the current one (old ID stops working)."""
    if _active_key(db, user.id) is None:
        raise HTTPException(status_code=409, detail="set up encryption keys first")
    _deactivate(db, user)
    handle = new_tijori_id()
    while db.scalars(select(TijoriHandle).where(TijoriHandle.handle == handle)).first():
        handle = new_tijori_id()
    db.add(TijoriHandle(user_id=user.id, handle=handle))
    db.commit()
    record_event(db, user.id, "tijori_id.rotated", {})
    return TijoriIdOut(tijori_id=format_tijori_id(handle))


@router.delete("/me/tijori-id", response_model=TijoriIdOut)
def revoke_tijori_id(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> TijoriIdOut:
    """Opt out: vendors can no longer deliver to this user."""
    _deactivate(db, user)
    db.commit()
    record_event(db, user.id, "tijori_id.revoked", {})
    return TijoriIdOut(tijori_id=None)


# =============================================================================
# User-facing: inbox
# =============================================================================


def _inbox_item(db: Session, d: PartnerDelivery) -> InboxItemOut:
    partner = db.get(Partner, d.partner_id)
    return InboxItemOut(
        id=d.id,
        partner_name=partner.name if partner else "Unknown sender",
        partner_kind=partner.kind if partner else "",
        category=d.category,
        subtype_meta=d.subtype_meta,
        title_meta=d.title_meta,
        status=d.status,
        created_at=_aware(d.created_at).isoformat(),
        expires_at=_aware(d.expires_at).isoformat(),
        fields=[SealedField(**f) for f in (d.fields or [])],
    )


def _pending_delivery(db: Session, user: User, delivery_id: str) -> PartnerDelivery:
    d = db.get(PartnerDelivery, delivery_id)
    # 404 for other users' items: don't confirm they exist.
    if d is None or d.recipient_user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    if d.status != "pending":
        raise HTTPException(status_code=409, detail=f"already {d.status}")
    if _aware(d.expires_at) < _now():
        raise HTTPException(status_code=410, detail="delivery expired")
    return d


def _close(d: PartnerDelivery, new_status: str) -> None:
    d.status = new_status
    d.decided_at = _now()
    d.fields = []  # erase the inbox copy of the ciphertext


@router.get("/inbox", response_model=list[InboxItemOut])
def list_inbox(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[InboxItemOut]:
    items = db.scalars(
        select(PartnerDelivery)
        .where(
            PartnerDelivery.recipient_user_id == user.id,
            PartnerDelivery.status == "pending",
        )
        .order_by(PartnerDelivery.created_at.desc())
    ).all()
    now = _now()
    return [_inbox_item(db, d) for d in items if _aware(d.expires_at) >= now]


@router.post("/inbox/{delivery_id}/accept", response_model=RecordOut, status_code=201)
def accept_delivery(
    delivery_id: str,
    body: InboxAcceptIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecordOut:
    d = _pending_delivery(db, user, delivery_id)
    member = require_membership(db, user, body.family_id)
    if member.role not in {"owner", "member"}:
        raise HTTPException(status_code=403, detail="forbidden")
    partner = db.get(Partner, d.partner_id)

    if body.record_id is not None:
        # The app opened the delivery and saved it as its own record
        # (ADR-005 F2); only close the delivery. The vendor's ciphertext is
        # erased with it, never copied.
        rec = db.get(Record, body.record_id)
        if rec is None or rec.owner_user_id != user.id or rec.family_id != body.family_id:
            raise HTTPException(status_code=404, detail="record not found")
        _close(d, "accepted")
        d.record_id = rec.id
        db.commit()
        record_event(
            db,
            user.id,
            "inbox.accepted",
            {"delivery_id": d.id, "record_id": rec.id, "partner_id": d.partner_id,
             "resealed_on_device": True},
        )
        return _serialize(db, user, rec)

    key = _owner_key(db, user.id)
    rec = Record(
        family_id=body.family_id,
        category=d.category,
        subtype_meta=d.subtype_meta,
        title_meta=d.title_meta or (partner.name if partner else ""),
        owner_user_id=user.id,
    )
    db.add(rec)
    db.flush()
    insert_encrypted_fields(db, rec, [SealedField(**f) for f in d.fields], key)
    _close(d, "accepted")
    d.record_id = rec.id
    db.commit()
    record_event(
        db,
        user.id,
        "inbox.accepted",
        {"delivery_id": d.id, "record_id": rec.id, "partner_id": d.partner_id},
    )
    return _serialize(db, user, rec)


@router.post("/inbox/{delivery_id}/reject", status_code=204, response_class=Response)
def reject_delivery(
    delivery_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    d = _pending_delivery(db, user, delivery_id)
    _close(d, "rejected")
    db.commit()
    record_event(
        db, user.id, "inbox.rejected", {"delivery_id": d.id, "partner_id": d.partner_id}
    )
    return Response(status_code=204)
