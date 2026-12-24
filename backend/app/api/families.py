"""Family and membership management (R7)."""
from __future__ import annotations

import base64
import binascii

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    Activity,
    Family,
    FamilyContact,
    FamilyMember,
    ObjectCrypto,
    Record,
    RecordField,
    ShareGrant,
    User,
    UserKey,
    WrappedDEK,
)
from app.schemas import (
    ContactDetailsIn,
    ContactIn,
    ContactOut,
    FamilyIn,
    FamilyOut,
    MemberIn,
    Sealed,
)
from app.services.account_deletion import delete_records
from app.services import consent_ledger, plans
from app.services.attachment_shares import drop_record_wraps
from app.services.audit import record_event
from app.services.authz import is_family_owner, require_membership, require_owner
from app.services.keys import trusted_key
from app.services.push import notify_user
from app.services.review_accounts import refuse_unless_review_pair

router = APIRouter()


@router.post("/families", response_model=FamilyOut, status_code=201)
def create_family(
    body: FamilyIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> FamilyOut:
    plans.check_new_family(db, user)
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
    mine = [
        FamilyOut(id=f.id, name_meta=f.name_meta, region=f.region, role=m.role)
        for f, m in rows
    ]
    # Families that put this user on their people list, after their own: as
    # a Family member they are a member (ADR-011); as a trusted contact a
    # "guest" who sees only what that family shares with them (ADR-003).
    member_of = {f.id for f in mine}
    listed = db.execute(
        select(Family, FamilyContact.relation)
        .join(FamilyContact, FamilyContact.family_id == Family.id)
        .where(FamilyContact.email == user.email.strip().lower())
        .order_by(Family.name_meta)
    ).all()
    out = list(mine)
    for f, relation in listed:
        if f.id in member_of:
            continue
        member_of.add(f.id)
        out.append(FamilyOut(
            id=f.id, name_meta=f.name_meta, region=f.region,
            role="member" if relation == "family" else "guest",
        ))
    return out


@router.post("/families/{family_id}/members", status_code=201)
def add_member(
    family_id: str,
    body: MemberIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    refuse_unless_review_pair(user, str(body.user_email))  # ADR-024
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
    """Only the family's owner manages its people list (ADR-011)."""
    return require_owner(db, user, family_id)


def _records_added_by(db: Session, family_id: str, account: User | None) -> int:
    """How many records a member added to the family (deleted if they are
    removed, ADR-011)."""
    if account is None:
        return 0
    return len(db.scalars(
        select(Record.id).where(
            Record.family_id == family_id, Record.owner_user_id == account.id
        )
    ).all())


def _contact_out(db: Session, c: FamilyContact, viewer: User | None = None) -> ContactOut:
    account = db.scalars(select(User).where(User.email == c.email)).first()
    key = trusted_key(db, account.id) if account is not None and account.status == "active" else None
    owner_view = viewer is not None and is_family_owner(db, viewer, c.family_id)
    return ContactOut(
        id=c.id,
        email=c.email,
        name=c.name,
        relation=c.relation,
        relationship=c.relationship,
        status="active" if key is not None else "pending",
        details=_details_for(db, c, viewer),
        user_id=account.id if key is not None else "",
        account_public_key=base64.b64encode(key.public_key).decode() if key is not None else "",
        records_added=(
            _records_added_by(db, c.family_id, account)
            if owner_view and c.relation == "family" else 0
        ),
    )


def _member_out(db: Session, member: FamilyMember) -> ContactOut | None:
    """A stored member (e.g. the family's owner) shown on other members'
    people list, so they can share with them. Id "member:<user id>"."""
    account = db.get(User, member.user_id)
    if account is None:
        return None
    key = trusted_key(db, account.id) if account.status == "active" else None
    return ContactOut(
        id=f"member:{account.id}",
        email=account.email,
        name=account.display_name or "",
        relation="family",
        relationship="Family owner" if member.role == "owner" else "",
        status="active" if key is not None else "pending",
        user_id=account.id if key is not None else "",
        account_public_key=base64.b64encode(key.public_key).decode() if key is not None else "",
    )


def _details_for(db: Session, c: FamilyContact, viewer: User | None) -> Sealed | None:
    """The private details, if they were sealed for [viewer]."""
    if viewer is None or not c.details_ciphertext or not c.details_crypto_id:
        return None
    keys = select(UserKey.id).where(UserKey.user_id == viewer.id)
    wrapped = db.scalars(
        select(WrappedDEK).where(
            WrappedDEK.crypto_id == c.details_crypto_id, WrappedDEK.user_key_id.in_(keys)
        )
    ).first()
    crypto = db.get(ObjectCrypto, c.details_crypto_id)
    if wrapped is None or crypto is None:
        return None
    return Sealed(
        ciphertext=base64.b64encode(c.details_ciphertext).decode(),
        nonce=base64.b64encode(crypto.nonce).decode(),
        wrapped_dek=base64.b64encode(wrapped.wrapped_dek).decode(),
    )


def _drop_details(db: Session, c: FamilyContact) -> None:
    old = c.details_crypto_id
    c.details_ciphertext = None
    c.details_crypto_id = None
    if old:
        db.flush()
        for wd in db.scalars(select(WrappedDEK).where(WrappedDEK.crypto_id == old)):
            db.delete(wd)
        db.flush()
        crypto = db.get(ObjectCrypto, old)
        if crypto is not None:
            db.delete(crypto)


@router.get("/families/{family_id}/contacts", response_model=list[ContactOut])
def list_contacts(
    family_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[ContactOut]:
    member = require_membership(db, user, family_id)
    contacts = db.scalars(
        select(FamilyContact)
        .where(FamilyContact.family_id == family_id)
        .order_by(FamilyContact.relation, FamilyContact.created_at)
    ).all()
    if member.role == "owner":
        return [_contact_out(db, c, user) for c in contacts]
    # Other members: the family's members only (they can share with no one
    # else, ADR-011), not themselves; the owner's trusted contacts stay private.
    me = user.email.strip().lower()
    stored = db.scalars(
        select(FamilyMember).where(
            FamilyMember.family_id == family_id, FamilyMember.user_id != user.id
        )
    ).all()
    listed_emails = {c.email for c in contacts}
    out = [
        m for m in (_member_out(db, s) for s in stored)
        if m is not None and m.email.lower() not in listed_emails
    ]
    out += [
        _contact_out(db, c, user)
        for c in contacts
        if c.relation == "family" and c.email != me
    ]
    return out


@router.post("/families/{family_id}/contacts/{contact_id}/confirm-request",
             status_code=204, response_class=Response)
def request_confirmation(
    family_id: str,
    contact_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """Asks a family member (with a Tijori account) to open Tijori so you can
    confirm each other's phones together (ADR-007). Only a push; the check
    itself never goes through the server."""
    require_membership(db, user, family_id)
    limiter.hit(f"confirm-request:{user.id}", 5, window_seconds=3600)
    if contact_id.startswith("member:"):
        stored = db.scalars(
            select(FamilyMember).where(
                FamilyMember.family_id == family_id,
                FamilyMember.user_id == contact_id.removeprefix("member:"),
            )
        ).first()
        if stored is None:
            raise HTTPException(status_code=404, detail="not found")
        account = db.get(User, stored.user_id)
    else:
        contact = db.get(FamilyContact, contact_id)
        if contact is None or contact.family_id != family_id:
            raise HTTPException(status_code=404, detail="not found")
        account = db.scalars(select(User).where(User.email == contact.email)).first()
    if account is None or account.status != "active":
        raise HTTPException(status_code=409, detail="They aren't on Tijori yet.")
    refuse_unless_review_pair(user, account.email)  # ADR-024
    notify_user(db, account.id, "confirm_request")
    record_event(db, user.id, "contact.confirm_requested",
                 {"family_id": family_id, "contact_id": contact_id})
    return Response(status_code=204)


@router.put("/families/{family_id}/contacts/{contact_id}/details", response_model=ContactOut)
def set_contact_details(
    family_id: str,
    contact_id: str,
    body: ContactDetailsIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ContactOut:
    """Private details (phone, notes, expected fee and days), sealed on the
    device for whoever writes them. null clears them."""
    _manager(db, user, family_id)
    contact = db.get(FamilyContact, contact_id)
    if contact is None or contact.family_id != family_id:
        raise HTTPException(status_code=404, detail="not found")
    _drop_details(db, contact)
    if body.details is not None:
        key = trusted_key(db, user.id)
        if key is None:
            raise HTTPException(status_code=409, detail="Set up your keys first.")
        try:
            ciphertext = base64.b64decode(body.details.ciphertext, validate=True)
            nonce = base64.b64decode(body.details.nonce, validate=True)
            wrapped = base64.b64decode(body.details.wrapped_dek, validate=True)
        except (binascii.Error, ValueError):
            raise HTTPException(status_code=422, detail="details must be base64") from None
        if len(ciphertext) > 4 * 1024:
            raise HTTPException(status_code=413, detail="details are too long")
        crypto = ObjectCrypto(nonce=nonce, key_version=1)
        db.add(crypto)
        db.flush()
        db.add(WrappedDEK(crypto_id=crypto.id, user_key_id=key.id, wrapped_dek=wrapped,
                          key_version=1))
        contact.details_ciphertext = ciphertext
        contact.details_crypto_id = crypto.id
    db.commit()
    record_event(
        db, user.id, "contact.details",
        {"family_id": family_id, "contact_id": contact_id, "cleared": body.details is None},
    )
    return _contact_out(db, contact, user)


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
    plans.check_new_person(db, family_id, body.relation)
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
    deleted = 0
    account = db.scalars(select(User).where(User.email == contact.email)).first()
    if account is not None and contact.relation == "family" and not db.scalars(
        select(FamilyMember.id).where(
            FamilyMember.family_id == family_id, FamilyMember.user_id == account.id
        )
    ).first():
        # Records they added as a member go with them (ADR-011, product owner
        # decision 4c). The app warns the owner with the count first.
        own = list(db.scalars(
            select(Record.id).where(
                Record.family_id == family_id, Record.owner_user_id == account.id
            )
        ))
        delete_records(db, own)
        deleted = len(own)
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
            drop_record_wraps(db, grant.record_id, key_ids)
            grant.status = "revoked"
            grant.attachment_scope = []
            revoked += 1
            # ADR-015: the share ended; recorded for the record's owner.
            shared = db.get(Record, grant.record_id)
            sharer = db.get(User, shared.owner_user_id) if shared else None
            if sharer is not None:
                consent_ledger.share_event(
                    db,
                    sharer_id=sharer.id,
                    sharer_email=sharer.email,
                    recipient_id=account.id,
                    recipient_email=account.email,
                    grant_id=grant.id,
                    category=shared.category,
                    action="withdrawn",
                    affirmative_action="member_removed",
                )

        # Tasks assigned to them on this family's records come back.
        for act in db.scalars(
            select(Activity).where(
                Activity.assignee_user_id == account.id,
                Activity.record_id.in_(family_records),
            )
        ).all():
            for crypto_id in (act.crypto_id, act.evidence_crypto_id):
                if not crypto_id:
                    continue
                for wd in db.scalars(
                    select(WrappedDEK).where(
                        WrappedDEK.crypto_id == crypto_id, WrappedDEK.user_key_id.in_(key_ids)
                    )
                ).all():
                    db.delete(wd)
            act.assignee_user_id = None
            if act.stage == "assigned":
                act.stage = "planned"

    # Tasks that named them as the helper keep going without one.
    for act in db.scalars(
        select(Activity).where(Activity.helper_contact_id == contact.id)
    ).all():
        act.helper_contact_id = None
    _drop_details(db, contact)
    db.delete(contact)
    db.commit()
    record_event(
        db, user.id, "contact.remove",
        {
            "family_id": family_id, "contact_id": contact_id,
            "shares_revoked": revoked, "records_deleted": deleted,
        },
    )
    return {"removed": True, "shares_revoked": revoked, "records_deleted": deleted}
