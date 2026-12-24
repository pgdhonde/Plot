"""Emergency-access workflow (R17)."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import EmergencyRequest, EmergencyRule, Record, User
from app.schemas import EmergencyRequestIn, EmergencyRuleIn
from app.services.audit import record_event
from app.services.authz import can_write_record
from app.services.review_accounts import refuse_unless_review_pair

router = APIRouter()


@router.post("/emergency/rules", status_code=201)
def create_rule(
    body: EmergencyRuleIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    refuse_unless_review_pair(  # ADR-024
        user, getattr(db.get(User, body.recipient_user_id), "email", None)
    )
    rec = db.get(Record, body.record_id)
    if rec is None or not can_write_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    rule = EmergencyRule(
        record_id=rec.id,
        recipient_user_id=body.recipient_user_id,
        verification=body.verification,
        delay_hours=body.delay_hours,
        field_scope=body.field_scope,
    )
    db.add(rule)
    db.commit()
    record_event(db, user.id, "emergency.rule", {"rule_id": rule.id})
    return {"id": rule.id}


@router.post("/emergency/requests", status_code=201)
def raise_request(
    body: EmergencyRequestIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    rule = db.get(EmergencyRule, body.rule_id)
    if rule is None or rule.recipient_user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    req = EmergencyRequest(rule_id=rule.id, requester_user_id=user.id, status="pending")
    db.add(req)
    db.commit()
    record_event(db, user.id, "emergency.request", {"request_id": req.id, "rule_id": rule.id})
    return {"id": req.id, "status": "pending", "verification": rule.verification}


@router.post("/emergency/requests/{request_id}/release")
def release_request(
    request_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    """Release only after verification is satisfied; never bypasses ZK.

    Release = make the pre-wrapped material readable; it returns only the
    field scope the owner pre-designated.
    """
    req = db.get(EmergencyRequest, request_id)
    if req is None:
        raise HTTPException(status_code=404, detail="not found")
    rule = db.get(EmergencyRule, req.rule_id)
    rec = db.get(Record, rule.record_id)

    # Only the record owner / family writer approves the release.
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="only owner may approve")

    if rule.verification == "time-delay":
        created = req.created_at
        if created.tzinfo is None:
            created = created.replace(tzinfo=timezone.utc)
        earliest = created + timedelta(hours=rule.delay_hours)
        if datetime.now(timezone.utc) < earliest:
            raise HTTPException(status_code=425, detail="delay window not elapsed")

    req.status = "released"
    req.resolved_at = datetime.now(timezone.utc)
    db.commit()
    record_event(
        db, user.id, "emergency.release",
        {"request_id": request_id, "scope": rule.field_scope},
    )
    return {"status": "released", "field_scope": rule.field_scope}
