"""Family instructions on records, and daily check-ins (ADR-001).

An instruction ("Keep the Dadar house; do not sell without a recorded family
discussion") is sealed on the owner's device; the server keeps the record,
author and review date. Only the record's owner can read or change it.

A check-in is one answer a day ("covered" or "check") to the family question,
with an optional follow-up task. No free text.
"""
from __future__ import annotations

import base64
import binascii
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.api.records import _owner_key
from app.core.db import get_db
from app.models import (
    Activity,
    CheckinAnswer,
    ObjectCrypto,
    Record,
    RecordInstruction,
    User,
    UserKey,
    WrappedDEK,
)
from app.schemas import CheckinIn, CheckinOut, InstructionIn, InstructionOut, Sealed
from app.services.audit import record_event
from app.services.authz import can_write_record, owns_record, require_membership
from app.services.keys import trusted_key

router = APIRouter()

_MAX_INSTRUCTION = 8 * 1024


def _decode(value: str, what: str) -> bytes:
    try:
        return base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail=f"{what} must be base64") from None


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def _active_key(db: Session, user_id: str) -> UserKey | None:
    # Only the key fixed at crypto setup (ADR-005 F1).
    return trusted_key(db, user_id)


def _drop_crypto(db: Session, crypto_id: str | None) -> None:
    if not crypto_id:
        return
    for wd in db.scalars(select(WrappedDEK).where(WrappedDEK.crypto_id == crypto_id)):
        db.delete(wd)
    db.flush()
    old = db.get(ObjectCrypto, crypto_id)
    if old is not None:
        db.delete(old)


def _owned_record(db: Session, user: User, record_id: str, write: bool = False) -> Record:
    rec = db.get(Record, record_id)
    if rec is None or not owns_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    if write and not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    return rec


def _out(db: Session, ins: RecordInstruction, key: UserKey | None) -> InstructionOut:
    content = None
    if key is not None:
        crypto = db.get(ObjectCrypto, ins.crypto_id)
        wrapped = db.scalars(
            select(WrappedDEK).where(
                WrappedDEK.crypto_id == ins.crypto_id, WrappedDEK.user_key_id == key.id
            )
        ).first()
        if crypto is not None and wrapped is not None:
            content = Sealed(
                ciphertext=_b64(ins.ciphertext),
                nonce=_b64(crypto.nonce),
                wrapped_dek=_b64(wrapped.wrapped_dek),
            )
    return InstructionOut(
        id=ins.id,
        record_id=ins.record_id,
        content=content,
        review_on=ins.review_on,
        created_at=ins.created_at.isoformat(),
        updated_at=ins.updated_at.isoformat(),
    )


@router.put("/records/{record_id}/instruction", response_model=InstructionOut)
def put_instruction(
    record_id: str,
    body: InstructionIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> InstructionOut:
    rec = _owned_record(db, user, record_id, write=True)
    ciphertext = _decode(body.content.ciphertext, "content")
    if len(ciphertext) > _MAX_INSTRUCTION:
        raise HTTPException(status_code=413, detail="instruction is too long")
    key = _owner_key(db, user.id)
    crypto = ObjectCrypto(nonce=_decode(body.content.nonce, "nonce"), key_version=1)
    db.add(crypto)
    db.flush()
    db.add(WrappedDEK(
        crypto_id=crypto.id, user_key_id=key.id,
        wrapped_dek=_decode(body.content.wrapped_dek, "wrapped_dek"), key_version=1,
    ))
    ins = db.scalars(
        select(RecordInstruction).where(RecordInstruction.record_id == rec.id)
    ).first()
    created = ins is None
    if ins is None:
        ins = RecordInstruction(record_id=rec.id, created_by=user.id,
                                ciphertext=ciphertext, crypto_id=crypto.id)
        db.add(ins)
    else:
        old = ins.crypto_id
        ins.ciphertext = ciphertext
        ins.crypto_id = crypto.id
        ins.updated_at = datetime.now(timezone.utc)
        db.flush()
        _drop_crypto(db, old)
    ins.review_on = body.review_on.isoformat() if body.review_on else None
    db.commit()
    record_event(
        db, user.id, "instruction.create" if created else "instruction.update",
        {"record_id": rec.id, "instruction_id": ins.id},
    )
    return _out(db, ins, key)


@router.get("/records/{record_id}/instruction", response_model=InstructionOut)
def get_instruction(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> InstructionOut:
    rec = _owned_record(db, user, record_id)
    ins = db.scalars(
        select(RecordInstruction).where(RecordInstruction.record_id == rec.id)
    ).first()
    if ins is None:
        raise HTTPException(status_code=404, detail="no instruction yet")
    return _out(db, ins, _active_key(db, user.id))


@router.delete("/records/{record_id}/instruction", status_code=204, response_class=Response)
def delete_instruction(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> Response:
    rec = _owned_record(db, user, record_id, write=True)
    ins = db.scalars(
        select(RecordInstruction).where(RecordInstruction.record_id == rec.id)
    ).first()
    if ins is None:
        raise HTTPException(status_code=404, detail="no instruction yet")
    # Its steps stay as ordinary tasks.
    for act in db.scalars(select(Activity).where(Activity.instruction_id == ins.id)):
        act.instruction_id = None
    crypto_id = ins.crypto_id
    db.delete(ins)
    db.flush()
    _drop_crypto(db, crypto_id)
    db.commit()
    record_event(db, user.id, "instruction.delete", {"record_id": rec.id})
    return Response(status_code=204)


@router.get("/families/{family_id}/instructions", response_model=list[InstructionOut])
def list_family_instructions(
    family_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[InstructionOut]:
    """My instructions on my records in this family."""
    require_membership(db, user, family_id)
    rows = db.scalars(
        select(RecordInstruction)
        .join(Record, Record.id == RecordInstruction.record_id)
        .where(Record.family_id == family_id, Record.owner_user_id == user.id)
    ).all()
    key = _active_key(db, user.id)
    return [_out(db, ins, key) for ins in rows]


# =============================================================================
# Daily check-in
# =============================================================================


def _checkin_out(c: CheckinAnswer) -> CheckinOut:
    return CheckinOut(
        id=c.id, day=c.day, category_id=c.category_id, answer=c.answer,
        activity_id=c.activity_id,
    )


@router.post("/families/{family_id}/checkins", response_model=CheckinOut)
def answer_checkin(
    family_id: str,
    body: CheckinIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> CheckinOut:
    """Today's answer. Answering again the same day replaces it."""
    require_membership(db, user, family_id)
    if body.activity_id:
        act = db.get(Activity, body.activity_id)
        rec = db.get(Record, act.record_id) if act else None
        if rec is None or rec.owner_user_id != user.id or rec.family_id != family_id:
            raise HTTPException(status_code=422, detail="not one of your tasks here")
    day = body.day.isoformat()
    row = db.scalars(
        select(CheckinAnswer).where(
            CheckinAnswer.user_id == user.id,
            CheckinAnswer.family_id == family_id,
            CheckinAnswer.day == day,
        )
    ).first()
    if row is None:
        row = CheckinAnswer(user_id=user.id, family_id=family_id, day=day)
        db.add(row)
    row.category_id = body.category_id
    row.answer = body.answer
    row.activity_id = body.activity_id
    db.commit()
    record_event(db, user.id, "checkin.answer", {"family_id": family_id, "day": day})
    return _checkin_out(row)


@router.get("/families/{family_id}/checkins", response_model=list[CheckinOut])
def list_checkins(
    family_id: str,
    since: str | None = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[CheckinOut]:
    require_membership(db, user, family_id)
    q = select(CheckinAnswer).where(
        CheckinAnswer.user_id == user.id, CheckinAnswer.family_id == family_id
    )
    if since:
        q = q.where(CheckinAnswer.day >= since[:10])
    return [_checkin_out(c) for c in db.scalars(q.order_by(CheckinAnswer.day)).all()]
