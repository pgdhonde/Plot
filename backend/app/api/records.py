"""Zero-knowledge records, links, activities, continuity (R2, R8, R9, R10, R11)."""
from __future__ import annotations

import base64

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import (
    Activity,
    ContinuityInstruction,
    ObjectCrypto,
    Record,
    RecordField,
    RecordLink,
    User,
    WrappedDEK,
    UserKey,
)
from app.schemas import (
    ActivityIn,
    ContinuityIn,
    LinkIn,
    RecordFieldOut,
    RecordIn,
    RecordOut,
)
from app.services.audit import record_event
from app.services.authz import (
    can_read_record,
    can_write_record,
    readable_field_scope,
    require_membership,
)
from app.services.categories import CATEGORY_IDS

router = APIRouter()


def _owner_key(db: Session, user_id: str) -> UserKey:
    key = db.scalars(
        select(UserKey).where(UserKey.user_id == user_id, UserKey.active).order_by(
            UserKey.version.desc()
        )
    ).first()
    if key is None:
        raise HTTPException(status_code=409, detail="register a device key first")
    return key


@router.post("/records", response_model=RecordOut, status_code=201)
def create_record(
    body: RecordIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> RecordOut:
    if body.category not in CATEGORY_IDS:
        raise HTTPException(status_code=422, detail="unknown category")
    require_membership(db, user, body.family_id)
    key = _owner_key(db, user.id)

    rec = Record(
        family_id=body.family_id,
        category=body.category,
        subtype_meta=body.subtype_meta,
        title_meta=body.title_meta,
        owner_user_id=user.id,
    )
    db.add(rec)
    db.flush()

    for f in body.fields:
        crypto = ObjectCrypto(nonce=base64.b64decode(f.nonce), key_version=f.key_version)
        db.add(crypto)
        db.flush()
        db.add(
            RecordField(
                record_id=rec.id,
                field_key=f.field_key,
                ciphertext=base64.b64decode(f.ciphertext),
                crypto_id=crypto.id,
            )
        )
        db.add(
            WrappedDEK(
                crypto_id=crypto.id,
                user_key_id=key.id,
                wrapped_dek=base64.b64decode(f.wrapped_dek),
                key_version=f.key_version,
            )
        )
    db.commit()
    record_event(db, user.id, "record.create", {"record_id": rec.id, "category": rec.category})
    return _serialize(db, user, rec)


@router.get("/records/{record_id}", response_model=RecordOut)
def get_record(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> RecordOut:
    rec = db.get(Record, record_id)
    if rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    return _serialize(db, user, rec)


@router.get("/families/{family_id}/records", response_model=list[RecordOut])
def list_records(
    family_id: str,
    category: str | None = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[RecordOut]:
    require_membership(db, user, family_id)
    q = select(Record).where(Record.family_id == family_id)
    if category:
        q = q.where(Record.category == category)
    return [_serialize(db, user, r) for r in db.scalars(q)]


@router.post("/records/{record_id}/links", status_code=201)
def link_records(
    record_id: str,
    body: LinkIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    rec = db.get(Record, record_id)
    other = db.get(Record, body.to_record)
    if rec is None or other is None:
        raise HTTPException(status_code=404, detail="not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    # Bidirectional typed link (R9).
    db.add(RecordLink(from_record=rec.id, to_record=other.id, topic=body.topic))
    db.add(RecordLink(from_record=other.id, to_record=rec.id, topic=rec.category))
    db.commit()
    record_event(db, user.id, "record.link", {"from": rec.id, "to": other.id})
    return {"linked": True}


@router.get("/records/{record_id}/links")
def get_links(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    rec = db.get(Record, record_id)
    if rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    links = db.scalars(select(RecordLink).where(RecordLink.from_record == record_id)).all()
    return [{"to_record": lnk.to_record, "topic": lnk.topic} for lnk in links]


@router.post("/records/{record_id}/activities", status_code=201)
def add_activity(
    record_id: str,
    body: ActivityIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    rec = db.get(Record, record_id)
    if rec is None or not can_write_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    crypto_id = None
    if body.ciphertext and body.nonce:
        crypto = ObjectCrypto(nonce=base64.b64decode(body.nonce))
        db.add(crypto)
        db.flush()
        crypto_id = crypto.id
    act = Activity(
        record_id=rec.id,
        kind=body.kind,
        priority=body.priority,
        due=body.due,
        assignee_meta=body.assignee_meta,
        status=body.status,
        title_meta=body.title_meta,
        ciphertext=base64.b64decode(body.ciphertext) if body.ciphertext else None,
        crypto_id=crypto_id,
    )
    db.add(act)
    db.commit()
    record_event(db, user.id, "activity.create", {"record_id": rec.id, "kind": body.kind})
    return {"id": act.id}


@router.get("/records/{record_id}/activities")
def list_activities(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    rec = db.get(Record, record_id)
    if rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    acts = db.scalars(select(Activity).where(Activity.record_id == record_id)).all()
    return [
        {
            "id": a.id,
            "kind": a.kind,
            "priority": a.priority,
            "due": a.due,
            "status": a.status,
            "title_meta": a.title_meta,
        }
        for a in acts
    ]


@router.post("/records/{record_id}/continuity", status_code=201)
def add_continuity(
    record_id: str,
    body: ContinuityIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    rec = db.get(Record, record_id)
    if rec is None or not can_write_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    crypto = ObjectCrypto(nonce=base64.b64decode(body.nonce))
    db.add(crypto)
    db.flush()
    ci = ContinuityInstruction(
        record_id=rec.id,
        trigger=body.trigger,
        ciphertext=base64.b64decode(body.ciphertext),
        crypto_id=crypto.id,
        helper_meta=body.helper_meta,
    )
    db.add(ci)
    # Owner's wrapped DEK so they can decrypt their own instruction later.
    key = _owner_key(db, user.id)
    db.add(
        WrappedDEK(
            crypto_id=crypto.id, user_key_id=key.id, wrapped_dek=base64.b64decode(body.wrapped_dek)
        )
    )
    db.commit()
    record_event(db, user.id, "continuity.create", {"record_id": rec.id, "trigger": body.trigger})
    return {"id": ci.id}


def _serialize(db: Session, user: User, rec: Record) -> RecordOut:
    scope = readable_field_scope(db, user, rec)  # None = all; set = restricted
    key = db.scalars(
        select(UserKey).where(UserKey.user_id == user.id, UserKey.active)
    ).first()
    out_fields: list[RecordFieldOut] = []
    for f in rec.fields:
        if scope is not None and f.field_key not in scope:
            continue
        crypto = db.get(ObjectCrypto, f.crypto_id)
        wrapped = None
        if key:
            wd = db.scalars(
                select(WrappedDEK).where(
                    WrappedDEK.crypto_id == f.crypto_id, WrappedDEK.user_key_id == key.id
                )
            ).first()
            wrapped = base64.b64encode(wd.wrapped_dek).decode() if wd else None
        out_fields.append(
            RecordFieldOut(
                field_key=f.field_key,
                ciphertext=base64.b64encode(f.ciphertext).decode(),
                nonce=base64.b64encode(crypto.nonce).decode(),
                wrapped_dek=wrapped,
                key_version=crypto.key_version,
            )
        )
    return RecordOut(
        id=rec.id,
        family_id=rec.family_id,
        category=rec.category,
        subtype_meta=rec.subtype_meta,
        title_meta=rec.title_meta,
        owner_user_id=rec.owner_user_id,
        fields=out_fields,
    )
