"""Tasks, reminders, alerts and risks attached to records (R13), with the
family workflow of ADR-001: steps of an instruction, an assignee, stages,
evidence and the owner's approval.

Zero-knowledge: the title, notes and evidence are sealed on the device. The
server keeps only what it needs to sort, roll up, remind and enforce the
workflow: kind, priority, due date, status/stage, assignee, helper and the
category ids that must be reviewed first.

Access (model A): the record's owner has the task. An assignee — one of the
family's people with a Tijori account — gets that one task only (its keys are
re-wrapped to them on the owner's device), never the record.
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
from app.core.ratelimit import limiter
from app.models import (
    Activity,
    FamilyContact,
    ObjectCrypto,
    Record,
    RecordInstruction,
    User,
    UserKey,
    WrappedDEK,
)
from app.schemas import (
    ActivityIn,
    ActivityOut,
    ActivityUpdate,
    AssigneeLookupIn,
    AssigneeOut,
    AssignIn,
    MultiSealed,
    Sealed,
)
from app.services.audit import record_event
from app.services.authz import (
    can_read_record,
    can_write_record,
    owns_record,
    require_membership,
)
from app.services.push import notify_user
from app.services.keys import trusted_key
from app.services.review_accounts import refuse_unless_review_pair

router = APIRouter()

_MAX_CONTENT = 16 * 1024  # title + notes; plenty for text
_MAX_EVIDENCE = 8 * 1024
LOOKUPS_PER_HOUR = 30

# Stages an assignee may move a task to. Only the owner approves ("done").
_ASSIGNEE_STAGES = {"assigned", "doing", "waiting", "evidence", "review"}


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


def _put_wrap(db: Session, crypto_id: str, key: UserKey, wrapped: bytes) -> None:
    existing = db.scalars(
        select(WrappedDEK).where(
            WrappedDEK.crypto_id == crypto_id, WrappedDEK.user_key_id == key.id
        )
    ).first()
    if existing is not None:
        existing.wrapped_dek = wrapped
    else:
        db.add(WrappedDEK(crypto_id=crypto_id, user_key_id=key.id, wrapped_dek=wrapped,
                          key_version=1))


def _drop_user_wraps(db: Session, crypto_id: str | None, user_id: str) -> None:
    if not crypto_id:
        return
    keys = select(UserKey.id).where(UserKey.user_id == user_id)
    for wd in db.scalars(
        select(WrappedDEK).where(
            WrappedDEK.crypto_id == crypto_id, WrappedDEK.user_key_id.in_(keys)
        )
    ):
        db.delete(wd)


def _seal(
    db: Session,
    act: Activity,
    content: Sealed,
    key: UserKey,
    extra: dict[str, str] | None = None,
) -> None:
    """Store sealed content with a fresh crypto row and its wrapped DEKs."""
    ciphertext = _decode(content.ciphertext, "content")
    if len(ciphertext) > _MAX_CONTENT:
        raise HTTPException(status_code=413, detail="title and notes are too long")
    old_crypto = act.crypto_id
    crypto = ObjectCrypto(nonce=_decode(content.nonce, "nonce"), key_version=1)
    db.add(crypto)
    db.flush()
    act.ciphertext = ciphertext
    act.crypto_id = crypto.id
    _put_wrap(db, crypto.id, key, _decode(content.wrapped_dek, "wrapped_dek"))
    for user_id, wrapped in (extra or {}).items():
        other = _active_key(db, user_id)
        if other is not None:
            _put_wrap(db, crypto.id, other, _decode(wrapped, "wrapped_dek"))
    _drop_crypto(db, old_crypto)


def _seal_evidence(db: Session, act: Activity, ev: MultiSealed, allowed: set[str]) -> None:
    """Evidence must be readable by the record owner and the assignee."""
    unknown = set(ev.wraps) - allowed
    if unknown:
        raise HTTPException(status_code=422, detail="evidence keys for unknown people")
    missing = allowed - set(ev.wraps)
    if missing:
        raise HTTPException(
            status_code=422, detail="evidence must be readable by the owner and assignee"
        )
    ciphertext = _decode(ev.ciphertext, "evidence")
    if len(ciphertext) > _MAX_EVIDENCE:
        raise HTTPException(status_code=413, detail="evidence note is too long")
    old = act.evidence_crypto_id
    crypto = ObjectCrypto(nonce=_decode(ev.nonce, "nonce"), key_version=1)
    db.add(crypto)
    db.flush()
    for user_id, wrapped in ev.wraps.items():
        key = _active_key(db, user_id)
        if key is None:
            raise HTTPException(status_code=409, detail="a reader has no key yet")
        _put_wrap(db, crypto.id, key, _decode(wrapped, "wrapped_dek"))
    act.evidence_ciphertext = ciphertext
    act.evidence_crypto_id = crypto.id
    _drop_crypto(db, old)


def _sealed_for(db: Session, crypto_id: str | None, blob: bytes | None,
                key: UserKey | None) -> Sealed | None:
    if not blob or not crypto_id or key is None:
        return None
    crypto = db.get(ObjectCrypto, crypto_id)
    wrapped = db.scalars(
        select(WrappedDEK).where(
            WrappedDEK.crypto_id == crypto_id, WrappedDEK.user_key_id == key.id
        )
    ).first()
    if crypto is None or wrapped is None:
        return None
    return Sealed(
        ciphertext=_b64(blob), nonce=_b64(crypto.nonce), wrapped_dek=_b64(wrapped.wrapped_dek)
    )


def _name(user: User | None) -> str:
    if user is None:
        return ""
    return user.display_name or user.email.split("@")[0]


def _out(db: Session, act: Activity, key: UserKey | None, mine: bool = True) -> ActivityOut:
    assignee = db.get(User, act.assignee_user_id) if act.assignee_user_id else None
    rec = db.get(Record, act.record_id)
    extra: dict = {}
    if rec is not None:
        owner_key = _active_key(db, rec.owner_user_id)
        extra["owner_user_id"] = rec.owner_user_id
        extra["owner_public_key"] = _b64(owner_key.public_key) if owner_key else ""
    if assignee is not None:
        assignee_key = _active_key(db, assignee.id)
        extra["assignee_public_key"] = _b64(assignee_key.public_key) if assignee_key else ""
    if not mine and rec is not None:
        extra.update(
            record_title=rec.title_meta or "",
            record_category=rec.category,
            owner_name=_name(db.get(User, rec.owner_user_id)),
        )
    return ActivityOut(
        id=act.id,
        record_id=act.record_id,
        kind=act.kind,
        priority=act.priority,
        due=act.due,
        status=act.status,
        content=_sealed_for(db, act.crypto_id, act.ciphertext, key),
        created_at=act.created_at.isoformat(),
        instruction_id=act.instruction_id,
        step_order=act.step_order or 0,
        stage=act.stage or ("done" if act.status == "Done" else "planned"),
        assignee_user_id=act.assignee_user_id,
        assignee_name=_name(assignee),
        assignee_email=assignee.email if assignee is not None and mine else "",
        helper_contact_id=act.helper_contact_id,
        requires=list(act.requires_meta or []),
        reviewed=list(act.reviewed_meta or []),
        evidence=_sealed_for(db, act.evidence_crypto_id, act.evidence_ciphertext, key),
        approved_by=act.approved_by,
        approved_at=act.approved_at.isoformat() if act.approved_at else None,
        mine=mine,
        **extra,
    )


def _owned_activity(db: Session, user: User, activity_id: str) -> tuple[Activity, Record]:
    act = db.get(Activity, activity_id)
    rec = db.get(Record, act.record_id) if act else None
    if act is None or rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    return act, rec


def _check_links(db: Session, rec: Record, instruction_id: str | None,
                 helper_contact_id: str | None) -> None:
    if instruction_id:
        ins = db.get(RecordInstruction, instruction_id)
        if ins is None or ins.record_id != rec.id:
            raise HTTPException(status_code=422, detail="instruction is not on this record")
    if helper_contact_id:
        contact = db.get(FamilyContact, helper_contact_id)
        if contact is None or contact.family_id != rec.family_id:
            raise HTTPException(status_code=422, detail="helper is not one of this family's people")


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
    _check_links(db, rec, body.instruction_id, body.helper_contact_id)
    key = _owner_key(db, user.id)
    if body.id is not None and db.get(Activity, body.id) is not None:
        raise HTTPException(status_code=409, detail="A task with this ID already exists.")
    act = Activity(
        record_id=rec.id,
        kind=body.kind,
        priority=body.priority,
        due=body.due.isoformat() if body.due else None,
        status=body.status,
        stage="done" if body.status == "Done" else "planned",
        instruction_id=body.instruction_id,
        step_order=body.step_order,
        requires_meta=list(dict.fromkeys(body.requires)),
        reviewed_meta=[],
        helper_contact_id=body.helper_contact_id,
        assignee_meta="",
        title_meta="",
    )
    if body.id is not None:
        act.id = body.id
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
    key = _active_key(db, user.id)
    acts = db.scalars(select(Activity).where(Activity.record_id == rec.id)).all()
    return [_out(db, a, key) for a in acts]


@router.get("/families/{family_id}/activities", response_model=list[ActivityOut])
def list_family_activities(
    family_id: str,
    status: str | None = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[ActivityOut]:
    """Everything across the family, for Family To-Do and the dashboard."""
    require_membership(db, user, family_id)
    q = select(Activity).join(Record, Record.id == Activity.record_id).where(
        Record.family_id == family_id, Record.owner_user_id == user.id
    )
    if status in ("Open", "Done"):
        q = q.where(Activity.status == status)
    key = _active_key(db, user.id)
    return [_out(db, a, key) for a in db.scalars(q).all()]


@router.get("/activities/assigned", response_model=list[ActivityOut])
def list_assigned_to_me(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[ActivityOut]:
    """Tasks on other people's records that were assigned to me."""
    key = _active_key(db, user.id)
    acts = db.scalars(
        select(Activity)
        .join(Record, Record.id == Activity.record_id)
        .where(Activity.assignee_user_id == user.id, Record.owner_user_id != user.id)
    ).all()
    return [_out(db, a, key, mine=False) for a in acts]


def _set_stage(db: Session, user: User, act: Activity, stage: str) -> None:
    """Move to [stage], enforcing the workflow's gates."""
    if stage == act.stage:
        return
    if stage == "review" and not act.evidence_ciphertext:
        raise HTTPException(
            status_code=422, detail="Add an evidence or completion note before review."
        )
    if stage == "done":
        if act.instruction_id or act.requires_meta:
            if not act.evidence_ciphertext:
                raise HTTPException(
                    status_code=422, detail="Add an evidence or completion note first."
                )
            pending = set(act.requires_meta or []) - set(act.reviewed_meta or [])
            if pending:
                raise HTTPException(
                    status_code=422,
                    detail="Review the linked categories first: " + ", ".join(sorted(pending)),
                )
        act.status = "Done"
        act.approved_by = user.id
        act.approved_at = datetime.now(timezone.utc)
    elif act.stage == "done" or act.status == "Done":
        # Reopened.
        act.status = "Open"
        act.approved_by = None
        act.approved_at = None
    act.stage = stage


@router.patch("/activities/{activity_id}", response_model=ActivityOut)
def update_activity(
    activity_id: str,
    body: ActivityUpdate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ActivityOut:
    act = db.get(Activity, activity_id)
    rec = db.get(Record, act.record_id) if act else None
    if act is None or rec is None:
        raise HTTPException(status_code=404, detail="not found")
    is_owner = can_read_record(db, user, rec) and can_write_record(db, user, rec)
    is_assignee = act.assignee_user_id == user.id and not is_owner
    if not is_owner and not is_assignee:
        if can_read_record(db, user, rec):
            raise HTTPException(status_code=403, detail="forbidden")
        raise HTTPException(status_code=404, detail="not found")

    changed: list[str] = []
    readers = {rec.owner_user_id} | ({act.assignee_user_id} if act.assignee_user_id else set())

    if is_assignee:
        owner_only = [
            body.priority, body.due, body.status, body.content, body.requires,
            body.reviewed, body.helper_contact_id, body.step_order,
        ]
        if any(v is not None for v in owner_only) or body.clear_due or body.clear_helper:
            raise HTTPException(status_code=403, detail="Only the record's owner can change that.")
        if body.stage is not None and body.stage not in _ASSIGNEE_STAGES:
            raise HTTPException(status_code=403, detail="Only the record's owner can approve.")
        if act.stage == "done":
            raise HTTPException(status_code=409, detail="This task is already approved.")

    key = _active_key(db, user.id)
    if key is None:
        raise HTTPException(status_code=409, detail="Set up your keys first.")

    if is_owner:
        if body.priority is not None:
            act.priority = body.priority
            changed.append("priority")
        if body.clear_due:
            act.due = None
            changed.append("due")
        elif body.due is not None:
            act.due = body.due.isoformat()
            changed.append("due")
        if body.content is not None:
            extra = dict(body.content_wraps)
            if act.assignee_user_id and act.assignee_user_id not in extra:
                raise HTTPException(
                    status_code=422, detail="Re-wrap the task for its assignee too."
                )
            if set(extra) - readers:
                raise HTTPException(status_code=422, detail="keys for unknown people")
            _seal(db, act, body.content, _owner_key(db, user.id), extra)
            changed.append("content")
        if body.requires is not None:
            act.requires_meta = list(dict.fromkeys(body.requires))
            act.reviewed_meta = [c for c in (act.reviewed_meta or []) if c in act.requires_meta]
            changed.append("requires")
        if body.reviewed is not None:
            if set(body.reviewed) - set(act.requires_meta or []):
                raise HTTPException(status_code=422, detail="not a linked category of this task")
            act.reviewed_meta = list(dict.fromkeys(body.reviewed))
            changed.append("reviewed")
        if body.clear_helper:
            act.helper_contact_id = None
            changed.append("helper")
        elif body.helper_contact_id is not None:
            _check_links(db, rec, None, body.helper_contact_id)
            act.helper_contact_id = body.helper_contact_id
            changed.append("helper")
        if body.step_order is not None:
            act.step_order = body.step_order
            changed.append("step_order")

    if body.evidence is not None:
        _seal_evidence(db, act, body.evidence, readers)
        changed.append("evidence")

    # Older clients send status; it maps onto the stages.
    target = body.stage
    if target is None and body.status is not None:
        target = "done" if body.status == "Done" else (
            "doing" if act.stage == "done" else act.stage
        )
    if target is not None and target != act.stage:
        before = act.stage
        _set_stage(db, user, act, target)
        changed.append("stage")
        record_event(
            db, user.id, "activity.approve" if target == "done" else "activity.stage",
            {"activity_id": act.id, "from": before, "to": target},
        )
        if target == "review" and is_assignee:
            notify_user(db, rec.owner_user_id, "review")

    db.commit()
    record_event(
        db, user.id, "activity.update", {"activity_id": act.id, "changed": changed}
    )
    return _out(db, act, key, mine=is_owner)


@router.post("/activities/{activity_id}/assignee-lookup", response_model=AssigneeOut)
def lookup_assignee(
    activity_id: str,
    body: AssigneeLookupIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> AssigneeOut:
    """The assignee's public key, so the owner's device can re-wrap the
    task's keys for them. Only the family's people can be assigned."""
    refuse_unless_review_pair(user, str(body.email))  # ADR-024
    act, rec = _owned_activity(db, user, activity_id)
    limiter.hit(f"assign-lookup:{user.id}", LOOKUPS_PER_HOUR, window_seconds=3600)
    person, key = _assignable(db, user, rec, str(body.email))
    return AssigneeOut(
        user_id=person.id,
        email=person.email,
        name=_name(person),
        public_key=_b64(key.public_key),
    )


def _assignable(db: Session, user: User, rec: Record, email: str) -> tuple[User, UserKey]:
    email = email.strip().lower()
    if email == user.email.lower():
        raise HTTPException(status_code=422, detail="That's you — leave it unassigned.")
    contact = db.scalars(
        select(FamilyContact).where(
            FamilyContact.family_id == rec.family_id, FamilyContact.email == email
        )
    ).first()
    if contact is None:
        raise HTTPException(
            status_code=403, detail="Add them as a family member or trusted contact first."
        )
    person = db.scalars(select(User).where(User.email == email)).first()
    key = _active_key(db, person.id) if person else None
    if person is None or person.status != "active" or key is None:
        raise HTTPException(
            status_code=404, detail="They need a Tijori account before you can assign tasks."
        )
    return person, key


@router.put("/activities/{activity_id}/assignee", response_model=ActivityOut)
def set_assignee(
    activity_id: str,
    body: AssignIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ActivityOut:
    if body.email is not None:
        refuse_unless_review_pair(user, str(body.email))  # ADR-024
    act, rec = _owned_activity(db, user, activity_id)
    previous = act.assignee_user_id
    if previous:
        _drop_user_wraps(db, act.crypto_id, previous)
        _drop_user_wraps(db, act.evidence_crypto_id, previous)
    if body.email is None:
        act.assignee_user_id = None
        if act.stage == "assigned":
            act.stage = "planned"
    else:
        person, key = _assignable(db, user, rec, str(body.email))
        if not body.content_wrapped_dek:
            raise HTTPException(status_code=422, detail="Re-wrap the task for them.")
        if act.crypto_id:
            _put_wrap(db, act.crypto_id, key, _decode(body.content_wrapped_dek, "wrapped_dek"))
        if act.evidence_crypto_id:
            if not body.evidence_wrapped_dek:
                raise HTTPException(status_code=422, detail="Re-wrap the evidence for them.")
            _put_wrap(
                db, act.evidence_crypto_id, key,
                _decode(body.evidence_wrapped_dek, "wrapped_dek"),
            )
        act.assignee_user_id = person.id
        if act.stage == "planned":
            act.stage = "assigned"
    db.commit()
    record_event(
        db, user.id, "activity.assign",
        {"activity_id": act.id, "from": previous, "to": act.assignee_user_id},
    )
    if act.assignee_user_id and act.assignee_user_id != previous:
        notify_user(db, act.assignee_user_id, "task")
    return _out(db, act, _active_key(db, user.id))


@router.delete("/activities/{activity_id}", status_code=204, response_class=Response)
def delete_activity(
    activity_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    act, _ = _owned_activity(db, user, activity_id)
    crypto_id, evidence_id = act.crypto_id, act.evidence_crypto_id
    db.delete(act)
    db.flush()
    _drop_crypto(db, crypto_id)
    _drop_crypto(db, evidence_id)
    db.commit()
    record_event(db, user.id, "activity.delete", {"activity_id": activity_id})
    return Response(status_code=204)

