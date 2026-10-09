"""Family and membership management (R7)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    Family,
    FamilyContact,
    FamilyMember,
    Record,
    RecordField,
    ShareGrant,
    User,
    UserKey,
    WrappedDEK,
)
from app.schemas import ContactIn, ContactOut, FamilyIn, FamilyOut, MemberIn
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


# =============================================================================
# People: family members and trusted contacts (sharing is only to these)
# =============================================================================

CONTACT_ADDS_PER_HOUR = 30


def _manager(db: Session, user: User, family_id: str) -> FamilyMember:
    member = require_membership(db, user, family_id)
    if member.role not in {"owner", "member"}:
        raise HTTPException(status_code=403, detail="forbidden")
    return member


def _contact_out(db: Session, c: FamilyContact) -> ContactOut:
    account = db.scalars(select(User).where(User.email == c.email)).first()
    has_key = account is not None and account.status == "active" and db.scalars(
        select(UserKey).where(UserKey.user_id == account.id, UserKey.active)
    ).first() is not None
    return ContactOut(
        id=c.id,
        email=c.email,
        name=c.name,
        relation=c.relation,
        relationship=c.relationship,
        status="active" if has_key else "pending",
    )


@router.get("/families/{family_id}/contacts", response_model=list[ContactOut])
def list_contacts(
    family_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[ContactOut]:
    require_membership(db, user, family_id)
    contacts = db.scalars(
        select(FamilyContact)
        .where(FamilyContact.family_id == family_id)
        .order_by(FamilyContact.relation, FamilyContact.created_at)
    ).all()
    return [_contact_out(db, c) for c in contacts]


@router.post("/families/{family_id}/contacts", response_model=ContactOut, status_code=201)
def add_contact(
    family_id: str,
    body: ContactIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ContactOut:
    _manager(db, user, family_id)
    limiter.hit(f"contact-add:{user.id}", CONTACT_ADDS_PER_HOUR, window_seconds=3600)
    email = str(body.email).strip().lower()
    if email == user.email.lower():
        raise HTTPException(status_code=422, detail="That's your own email.")
    exists = db.scalars(
        select(FamilyContact).where(
            FamilyContact.family_id == family_id, FamilyContact.email == email
        )
    ).first()
    if exists is not None:
        raise HTTPException(status_code=409, detail="Already in your people.")
    contact = FamilyContact(
        family_id=family_id,
        email=email,
        name=body.name.strip(),
        relation=body.relation,
        relationship=body.relationship.strip(),
        added_by=user.id,
    )
    db.add(contact)
    db.commit()
    record_event(
        db, user.id, "contact.add",
        {"family_id": family_id, "contact_id": contact.id, "relation": body.relation},
    )
    return _contact_out(db, contact)


@router.delete("/families/{family_id}/contacts/{contact_id}")
def remove_contact(
    family_id: str,
    contact_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Remove someone and stop everything this family shared with them."""
    _manager(db, user, family_id)
    contact = db.get(FamilyContact, contact_id)
    if contact is None or contact.family_id != family_id:
        raise HTTPException(status_code=404, detail="not found")

    revoked = 0
    account = db.scalars(select(User).where(User.email == contact.email)).first()
    if account is not None:
        key_ids = select(UserKey.id).where(UserKey.user_id == account.id)
        family_records = select(Record.id).where(Record.family_id == family_id)
        grants = db.scalars(
            select(ShareGrant).where(
                ShareGrant.recipient_user_id == account.id,
                ShareGrant.record_id.in_(family_records),
                ShareGrant.status == "active",
            )
        ).all()
        for grant in grants:
            crypto_ids = select(RecordField.crypto_id).where(
                RecordField.record_id == grant.record_id
            )
            for wd in db.scalars(
                select(WrappedDEK).where(
                    WrappedDEK.crypto_id.in_(crypto_ids), WrappedDEK.user_key_id.in_(key_ids)
                )
            ).all():
                db.delete(wd)
            grant.status = "revoked"
            revoked += 1

    db.delete(contact)
    db.commit()
    record_event(
        db, user.id, "contact.remove",
        {"family_id": family_id, "contact_id": contact_id, "shares_revoked": revoked},
    )
    return {"removed": True, "shares_revoked": revoked}
