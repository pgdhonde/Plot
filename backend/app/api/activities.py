"""Tasks, reminders, alerts and risks attached to records (R13).

Zero-knowledge: the title and notes are sealed on the device. The server
keeps only what it needs to sort, roll up and (later) remind: kind, priority,
due date and status.
"""
from __future__ import annotations

import base64
import binascii

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.api.records import _owner_key
from app.core.db import get_db
from app.models import Activity, ObjectCrypto, Record, User, UserKey, WrappedDEK
from app.schemas import ActivityIn, ActivityOut, ActivityUpdate, Sealed
from app.services.audit import record_event
from app.services.authz import (
    can_read_record,
    can_write_record,
    owns_record,
    require_membership,
)

router = APIRouter()

_MAX_CONTENT = 16 * 1024  # title + notes; plenty for text


def _decode(value: str, what: str) -> bytes:
    try:
        return base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail=f"{what} must be base64") from None


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def _seal(db: Session, act: Activity, content: Sealed, key: UserKey) -> None:
    """Store sealed content with a fresh crypto row and the owner's wrapped DEK."""
    ciphertext = _decode(content.ciphertext, "content")
    if len(ciphertext) > _MAX_CONTENT:
        raise HTTPException(status_code=413, detail="title and notes are too long")
    old_crypto = act.crypto_id
    crypto = ObjectCrypto(nonce=_decode(content.nonce, "nonce"), key_version=1)
    db.add(crypto)
    db.flush()
    act.ciphertext = ciphertext
    act.crypto_id = crypto.id
    db.add(
        WrappedDEK(
            crypto_id=crypto.id,
            user_key_id=key.id,
            wrapped_dek=_decode(content.wrapped_dek, "wrapped_dek"),
            key_version=1,
        )
    )
    if old_crypto:
        for wd in db.scalars(select(WrappedDEK).where(WrappedDEK.crypto_id == old_crypto)):
            db.delete(wd)
        db.flush()
        old = db.get(ObjectCrypto, old_crypto)
        if old is not None:
            db.delete(old)


def _out(db: Session, act: Activity, key: UserKey | None) -> ActivityOut:
    content = None
    if act.ciphertext and act.crypto_id and key is not None:
        crypto = db.get(ObjectCrypto, act.crypto_id)
        wrapped = db.scalars(
            select(WrappedDEK).where(
                WrappedDEK.crypto_id == act.crypto_id, WrappedDEK.user_key_id == key.id
            )
        ).first()
        if crypto is not None and wrapped is not None:
            content = Sealed(
                ciphertext=_b64(act.ciphertext),
                nonce=_b64(crypto.nonce),
                wrapped_dek=_b64(wrapped.wrapped_dek),
            )
    return ActivityOut(
        id=act.id,
        record_id=act.record_id,
        kind=act.kind,
        priority=act.priority,
        due=act.due,
        status=act.status,
        content=content,
        created_at=act.created_at.isoformat(),
    )


def _active_key(db: Session, user: User) -> UserKey | None:
    return db.scalars(
        select(UserKey)
        .where(UserKey.user_id == user.id, UserKey.active)
        .order_by(UserKey.version.desc())
    ).first()


def _writable_activity(db: Session, user: User, activity_id: str) -> Activity:
    act = db.get(Activity, activity_id)
    rec = db.get(Record, act.record_id) if act else None
    if act is None or rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    return act


@router.post("/records/{record_id}/activities", response_model=ActivityOut, status_code=201)
def create_activity(
    record_id: str,
    body: ActivityIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ActivityOut:
    rec = db.get(Record, record_id)
    if rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    key = _owner_key(db, user.id)
    act = Activity(
        record_id=rec.id,
        kind=body.kind,
        priority=body.priority,
        due=body.due.isoformat() if body.due else None,
        status=body.status,
        assignee_meta="",
        title_meta="",
    )
    db.add(act)
    db.flush()
    _seal(db, act, body.content, key)
    db.commit()
    record_event(
        db, user.id, "activity.create", {"activity_id": act.id, "record_id": rec.id, "kind": act.kind}
    )
    return _out(db, act, key)


@router.get("/records/{record_id}/activities", response_model=list[ActivityOut])
def list_record_activities(
    record_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[ActivityOut]:
    rec = db.get(Record, record_id)
    # A record's tasks and reminders are the owner's; sharing the record
    # doesn't share them.
    if rec is None or not owns_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    key = _active_key(db, user)
    acts = db.scalars(select(Activity).where(Activity.record_id == rec.id)).all()
    return [_out(db, a, key) for a in acts]


@router.get("/families/{family_id}/activities", response_model=list[ActivityOut])
def list_family_activities(
    family_id: str,
    status: str | None = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[ActivityOut]:
    """Everything across the family, for the Activity tab and dashboard."""
    require_membership(db, user, family_id)
    q = select(Activity).join(Record, Record.id == Activity.record_id).where(
        Record.family_id == family_id, Record.owner_user_id == user.id
    )
    if status in ("Open", "Done"):
        q = q.where(Activity.status == status)
    key = _active_key(db, user)
    return [_out(db, a, key) for a in db.scalars(q).all()]


@router.patch("/activities/{activity_id}", response_model=ActivityOut)
def update_activity(
    activity_id: str,
    body: ActivityUpdate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ActivityOut:
    act = _writable_activity(db, user, activity_id)
    key = _owner_key(db, user.id)
    changed: list[str] = []
    if body.priority is not None:
        act.priority = body.priority
        changed.append("priority")
    if body.clear_due:
        act.due = None
        changed.append("due")
    elif body.due is not None:
        act.due = body.due.isoformat()
        changed.append("due")
    if body.status is not None:
        act.status = body.status
        changed.append("status")
    if body.content is not None:
        _seal(db, act, body.content, key)
        changed.append("content")
    db.commit()
    record_event(
        db, user.id, "activity.update", {"activity_id": act.id, "changed": changed}
    )
    return _out(db, act, key)


@router.delete("/activities/{activity_id}", status_code=204, response_class=Response)
def delete_activity(
    activity_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    act = _writable_activity(db, user, activity_id)
    crypto_id = act.crypto_id
    db.delete(act)
    db.flush()
    if crypto_id:
        for wd in db.scalars(select(WrappedDEK).where(WrappedDEK.crypto_id == crypto_id)):
            db.delete(wd)
        db.flush()
        crypto = db.get(ObjectCrypto, crypto_id)
        if crypto is not None:
            db.delete(crypto)
    db.commit()
    record_event(db, user.id, "activity.delete", {"activity_id": activity_id})
    return Response(status_code=204)
