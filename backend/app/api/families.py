"""Family and membership management (R7)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import Family, FamilyMember, User
from app.schemas import FamilyIn, FamilyOut, MemberIn
from app.services.audit import record_event
from app.services.authz import require_membership

router = APIRouter()


@router.post("/families", response_model=FamilyOut, status_code=201)
def create_family(
    body: FamilyIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> FamilyOut:
    fam = Family(name_meta=body.name_meta, region=body.region)
    db.add(fam)
    db.flush()
    member = FamilyMember(family_id=fam.id, user_id=user.id, role="owner")
    db.add(member)
    db.commit()
    record_event(db, user.id, "family.create", {"family_id": fam.id})
    return FamilyOut(id=fam.id, name_meta=fam.name_meta, region=fam.region, role="owner")


@router.get("/families", response_model=list[FamilyOut])
def list_families(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[FamilyOut]:
    rows = db.execute(
        select(Family, FamilyMember)
        .join(FamilyMember, FamilyMember.family_id == Family.id)
        .where(FamilyMember.user_id == user.id)
    ).all()
    return [
        FamilyOut(id=f.id, name_meta=f.name_meta, region=f.region, role=m.role)
        for f, m in rows
    ]


@router.post("/families/{family_id}/members", status_code=201)
def add_member(
    family_id: str,
    body: MemberIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    member = require_membership(db, user, family_id)
    if member.role != "owner":
        raise HTTPException(status_code=403, detail="only owner may add members")
    target = db.scalars(select(User).where(User.email == body.user_email)).first()
    if target is None:
        raise HTTPException(status_code=404, detail="user not found")
    existing = db.scalars(
        select(FamilyMember).where(
            FamilyMember.family_id == family_id, FamilyMember.user_id == target.id
        )
    ).first()
    if existing:
        raise HTTPException(status_code=409, detail="already a member")
    new = FamilyMember(family_id=family_id, user_id=target.id, role=body.role)
    db.add(new)
    db.commit()
    record_event(db, user.id, "family.add_member", {"family_id": family_id, "user": target.id})
    return {"id": new.id, "role": new.role}
