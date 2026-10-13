"""Guided monetisation & emergency flows (R18).

Six steps per flow (see app/services/flow_blueprints.py). Steps must be done
in order, and from step 3 on the family must first record who has authority
to act. Outcomes, evidence references, people and the authority note are
sealed on the device; the server keeps only status, dates and the gate flag.

Planning aid only — not legal, tax or financial advice.
"""
from __future__ import annotations

import base64
import binascii

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import FlowRun, Record, User
from app.schemas import AuthorityIn, FlowIn, FlowStepIn, Sealed
from app.services.audit import record_event
from app.services.authz import (
    can_read_record,
    can_write_record,
    owns_record,
    require_membership,
)
from app.services.categories import by_id
from app.services.flow_blueprints import (
    AUTHORITY_GATE_STEP,
    TOTAL_STEPS,
    blueprints_for,
    get_blueprint,
)

router = APIRouter()

_MAX_SEALED = 16 * 1024


def _sealed_dict(content: Sealed) -> dict:
    """Validate a sealed payload before storing it in the run's JSON."""
    try:
        size = len(base64.b64decode(content.ciphertext, validate=True))
        base64.b64decode(content.nonce, validate=True)
        base64.b64decode(content.wrapped_dek, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail="content must be base64") from None
    if size > _MAX_SEALED:
        raise HTTPException(status_code=413, detail="notes are too long")
    return content.model_dump()


def _completed(run: FlowRun) -> int:
    return sum(
        1
        for k, s in (run.steps or {}).items()
        if k.isdigit() and s.get("status") == "Completed"
    )


def _out(run: FlowRun, rec: Record) -> dict:
    steps = run.steps or {}
    blueprint = get_blueprint(rec.category, run.variant)
    return {
        "id": run.id,
        "record_id": run.record_id,
        "variant": run.variant,
        "title": blueprint["title"] if blueprint else run.variant,
        "authority": run.authority,
        "authority_content": (steps.get("authority") or {}).get("content"),
        "steps": [
            {
                "index": i,
                "status": steps.get(str(i), {}).get("status", "Pending"),
                "date": steps.get(str(i), {}).get("date"),
                "reviewed": steps.get(str(i), {}).get("reviewed", False),
                "content": steps.get(str(i), {}).get("content"),
            }
            for i in range(TOTAL_STEPS)
        ],
        "completed_steps": _completed(run),
        "total_steps": TOTAL_STEPS,
        "created_at": run.created_at.isoformat(),
    }


def _run_for_write(db: Session, user: User, flow_id: str) -> tuple[FlowRun, Record]:
    run = db.get(FlowRun, flow_id)
    rec = db.get(Record, run.record_id) if run else None
    if run is None or rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    return run, rec


@router.get("/categories/{category_id}/flows")
def category_flows(category_id: str, _: User = Depends(get_current_user)) -> list[dict]:
    """The guided plans available for records in a category."""
    if by_id(category_id) is None:
        raise HTTPException(status_code=404, detail="unknown category")
    return blueprints_for(category_id)


@router.post("/flows", status_code=201)
def start_flow(
    body: FlowIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    rec = db.get(Record, body.record_id)
    if rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    if get_blueprint(rec.category, body.variant) is None:
        raise HTTPException(status_code=422, detail="unknown plan for this category")
    run = FlowRun(record_id=rec.id, variant=body.variant, scenario=body.scenario, steps={})
    db.add(run)
    db.commit()
    record_event(db, user.id, "flow.start", {"flow_id": run.id, "variant": body.variant})
    return _out(run, rec)


@router.get("/flows/{record_id}")
def list_flows(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    rec = db.get(Record, record_id)
    if rec is None or not owns_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    runs = db.scalars(select(FlowRun).where(FlowRun.record_id == record_id)).all()
    return [_out(r, rec) for r in runs]


@router.get("/families/{family_id}/flows")
def list_family_flows(
    family_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    require_membership(db, user, family_id)
    rows = db.execute(
        select(FlowRun, Record)
        .join(Record, Record.id == FlowRun.record_id)
        .where(Record.family_id == family_id, Record.owner_user_id == user.id)
    ).all()
    return [_out(run, rec) for run, rec in rows]


@router.post("/flows/{flow_id}/authority")
def set_authority(
    flow_id: str,
    body: AuthorityIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    run, rec = _run_for_write(db, user, flow_id)
    if body.authority and body.content is None:
        raise HTTPException(status_code=422, detail="record who confirmed authority")
    steps = dict(run.steps or {})
    if body.authority:
        steps["authority"] = {"content": _sealed_dict(body.content)}
    else:
        steps.pop("authority", None)
    run.steps = steps
    run.authority = body.authority
    db.commit()
    record_event(db, user.id, "flow.authority", {"flow_id": flow_id, "authority": body.authority})
    return _out(run, rec)


@router.post("/flows/{flow_id}/steps")
def complete_step(
    flow_id: str,
    body: FlowStepIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    run, rec = _run_for_write(db, user, flow_id)
    if not 0 <= body.step < TOTAL_STEPS:
        raise HTTPException(status_code=422, detail="invalid step index")

    # Earlier steps must be complete first.
    steps = dict(run.steps or {})
    for i in range(body.step):
        if steps.get(str(i), {}).get("status") != "Completed":
            raise HTTPException(status_code=409, detail="complete earlier steps first")

    # Authority gate (R18.2).
    if body.step >= AUTHORITY_GATE_STEP and not run.authority:
        raise HTTPException(status_code=409, detail="record authority before this step")

    if body.status == "Completed":
        if not body.reviewed:
            raise HTTPException(status_code=422, detail="confirm you reviewed the action")
        if body.content is None:
            raise HTTPException(status_code=422, detail="record the outcome/evidence reference")

    steps[str(body.step)] = {
        "status": body.status,
        "date": body.date.isoformat() if body.date else None,
        "reviewed": body.reviewed,
        "content": _sealed_dict(body.content) if body.content else None,
    }
    run.steps = steps
    db.commit()
    record_event(
        db, user.id, "flow.step", {"flow_id": flow_id, "step": body.step, "status": body.status}
    )
    return _out(run, rec)


@router.delete("/flows/{flow_id}", status_code=204, response_class=Response)
def delete_flow(
    flow_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> Response:
    run, _ = _run_for_write(db, user, flow_id)
    db.delete(run)
    db.commit()
    record_event(db, user.id, "flow.delete", {"flow_id": flow_id})
    return Response(status_code=204)
