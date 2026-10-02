"""Guided monetisation & emergency flows (R18)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import FlowRun, Record, User
from app.schemas import AuthorityIn, FlowIn, FlowStepIn
from app.services.audit import record_event
from app.services.authz import can_write_record

router = APIRouter()

TOTAL_STEPS = 6
AUTHORITY_GATE_STEP = 2  # steps >= 2 (0-indexed step 3+) require recorded authority


@router.post("/flows", status_code=201)
def start_flow(
    body: FlowIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    rec = db.get(Record, body.record_id)
    if rec is None or not can_write_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    run = FlowRun(record_id=rec.id, variant=body.variant, scenario=body.scenario, steps={})
    db.add(run)
    db.commit()
    record_event(db, user.id, "flow.start", {"flow_id": run.id, "variant": body.variant})
    return {"id": run.id, "total_steps": TOTAL_STEPS}


@router.get("/flows/{record_id}")
def list_flows(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    rec = db.get(Record, record_id)
    if rec is None or not can_write_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    runs = db.scalars(select(FlowRun).where(FlowRun.record_id == record_id)).all()
    return [
        {
            "id": r.id,
            "variant": r.variant,
            "scenario": r.scenario,
            "authority": r.authority,
            "completed_steps": sum(
                1 for s in r.steps.values() if s.get("status") == "Completed"
            ),
            "total_steps": TOTAL_STEPS,
        }
        for r in runs
    ]


@router.post("/flows/{flow_id}/authority")
def set_authority(
    flow_id: str,
    body: AuthorityIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    run = db.get(FlowRun, flow_id)
    if run is None:
        raise HTTPException(status_code=404, detail="not found")
    rec = db.get(Record, run.record_id)
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    if body.authority and not body.authority_note.strip():
        raise HTTPException(status_code=422, detail="record who confirmed authority")
    run.authority = body.authority
    db.commit()
    record_event(db, user.id, "flow.authority", {"flow_id": flow_id, "authority": body.authority})
    return {"authority": run.authority}


@router.post("/flows/{flow_id}/steps")
def complete_step(
    flow_id: str,
    body: FlowStepIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    run = db.get(FlowRun, flow_id)
    if run is None:
        raise HTTPException(status_code=404, detail="not found")
    rec = db.get(Record, run.record_id)
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    if not 0 <= body.step < TOTAL_STEPS:
        raise HTTPException(status_code=422, detail="invalid step index")

    # Earlier steps must be complete first.
    steps = dict(run.steps)
    for i in range(body.step):
        if steps.get(str(i), {}).get("status") != "Completed":
            raise HTTPException(status_code=409, detail="complete earlier steps first")

    # Authority gate (R18.2).
    if body.step >= AUTHORITY_GATE_STEP and not run.authority:
        raise HTTPException(status_code=409, detail="record authority before this step")

    if body.status == "Completed":
        if not body.reviewed:
            raise HTTPException(status_code=422, detail="confirm you reviewed the action")
        if not body.notes.strip():
            raise HTTPException(status_code=422, detail="record the outcome/evidence reference")

    steps[str(body.step)] = {
        "status": body.status,
        "notes": body.notes,
        "person_meta": body.person_meta,
        "date": body.date,
        "reviewed": body.reviewed,
    }
    run.steps = steps
    db.commit()
    record_event(db, user.id, "flow.step", {"flow_id": flow_id, "step": body.step})
    completed = sum(1 for s in steps.values() if s.get("status") == "Completed")
    return {"completed_steps": completed, "total_steps": TOTAL_STEPS}
