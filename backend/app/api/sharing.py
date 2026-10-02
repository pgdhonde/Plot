"""Granular sharing via envelope re-wrap (R15, R16)."""
from __future__ import annotations

import base64

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import (
    ObjectCrypto,
    Record,
    RecordField,
    ShareGrant,
    User,
    UserKey,
    WrappedDEK,
)
from app.schemas import ShareIn, ShareOut
from app.services.audit import record_event
from app.services.authz import can_write_record

router = APIRouter()


@router.post("/shares", response_model=ShareOut, status_code=201)
def create_share(
    body: ShareIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> ShareOut:
    rec = db.get(Record, body.record_id)
    if rec is None or not can_write_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    recipient = db.get(User, body.recipient_user_id)
    if recipient is None:
        raise HTTPException(status_code=404, detail="recipient not found")
    recip_key = db.scalars(
        select(UserKey).where(UserKey.user_id == recipient.id, UserKey.active).order_by(
            UserKey.version.desc()
        )
    ).first()
    if recip_key is None:
        # Pending until recipient establishes a device key (R16).
        grant = ShareGrant(
            record_id=rec.id,
            recipient_user_id=recipient.id,
            field_scope=body.field_scope,
            expires_at=body.expires_at,
            status="pending",
        )
        db.add(grant)
        db.commit()
        record_event(db, user.id, "share.pending", {"grant_id": grant.id})
        return ShareOut(
            id=grant.id, record_id=rec.id, recipient_user_id=recipient.id,
            field_scope=body.field_scope, status="pending", expires_at=body.expires_at,
        )

    # Store the recipient-wrapped DEKs produced on the owner's device.
    for f in rec.fields:
        if f.field_key not in body.field_scope:
            continue
        wrapped_b64 = body.recipient_wrapped_deks.get(f.field_key)
        if not wrapped_b64:
            raise HTTPException(status_code=422, detail=f"missing wrapped DEK for {f.field_key}")
        existing = db.scalars(
            select(WrappedDEK).where(
                WrappedDEK.crypto_id == f.crypto_id, WrappedDEK.user_key_id == recip_key.id
            )
        ).first()
        if existing:
            existing.wrapped_dek = base64.b64decode(wrapped_b64)
        else:
            db.add(
                WrappedDEK(
                    crypto_id=f.crypto_id,
                    user_key_id=recip_key.id,
                    wrapped_dek=base64.b64decode(wrapped_b64),
                )
            )

    grant = ShareGrant(
        record_id=rec.id,
        recipient_user_id=recipient.id,
        field_scope=body.field_scope,
        expires_at=body.expires_at,
        status="active",
    )
    db.add(grant)
    db.commit()
    record_event(
        db, user.id, "share.create",
        {"grant_id": grant.id, "recipient": recipient.id, "scope": body.field_scope},
    )
    return ShareOut(
        id=grant.id, record_id=rec.id, recipient_user_id=recipient.id,
        field_scope=body.field_scope, status="active", expires_at=body.expires_at,
    )


@router.delete("/shares/{grant_id}", status_code=200)
def revoke_share(
    grant_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    grant = db.get(ShareGrant, grant_id)
    if grant is None:
        raise HTTPException(status_code=404, detail="not found")
    rec = db.get(Record, grant.record_id)
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")

    recip_key = db.scalars(
        select(UserKey).where(UserKey.user_id == grant.recipient_user_id, UserKey.active)
    ).first()
    deleted = 0
    if recip_key:
        for f in rec.fields:
            wd = db.scalars(
                select(WrappedDEK).where(
                    WrappedDEK.crypto_id == f.crypto_id, WrappedDEK.user_key_id == recip_key.id
                )
            ).first()
            if wd:
                db.delete(wd)
                deleted += 1
    grant.status = "revoked"
    db.commit()
    record_event(db, user.id, "share.revoke", {"grant_id": grant_id, "deks_deleted": deleted})
    return {"revoked": True, "deks_deleted": deleted}


@router.get("/shares")
def list_shares(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    # Shares I granted (as record owner) or received.
    received = db.scalars(
        select(ShareGrant).where(ShareGrant.recipient_user_id == user.id)
    ).all()
    return [
        {
            "id": g.id,
            "record_id": g.record_id,
            "status": g.status,
            "field_scope": g.field_scope,
            "expires_at": g.expires_at,
        }
        for g in received
    ]
