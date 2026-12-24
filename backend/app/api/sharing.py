"""Granular sharing via envelope re-wrap (R15, R16).

How a share works:
1. The sharer's app looks up the recipient by their Tijori email and gets
   their public key (`POST /records/{id}/share-recipient`).
2. On the sharer's device, each chosen field's DEK is unwrapped and wrapped
   again to the recipient's public key.
3. `POST /shares` stores those wrapped DEKs plus a grant (record, recipient,
   fields, optional expiry). The server never sees a DEK or a value.
4. The recipient reads the record; the server returns only granted fields,
   with the DEKs wrapped for them, which their device unwraps.

Attached files (ADR-013) work the same way: the sharer's device re-wraps
each chosen file's name and content DEKs, stored in `attachment_wraps`, and
the grant lists the files in `attachment_scope`.

Revoking deletes the recipient's wrapped DEKs. No email is ever sent.
"""
from __future__ import annotations

import base64
import binascii
from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    AttachmentWrap,
    Family,
    Record,
    RecordAttachment,
    RecordField,
    ShareGrant,
    User,
    UserKey,
    WrappedDEK,
)
from app.schemas import RecipientLookupIn, RecipientOut, ShareIn, ShareOut
from app.services import consent_ledger
from app.services.attachment_shares import drop_record_wraps
from app.services.audit import record_event
from app.services.push import notify_user
from app.services.authz import (
    can_read_record,
    can_share_with,
    can_write_record,
    member_family_ids,
)
from app.services.keys import trusted_key
from app.services.review_accounts import refuse_unless_review_pair

router = APIRouter()

LOOKUPS_PER_HOUR = 30


def _active_key(db: Session, user_id: str) -> UserKey | None:
    # Only the key fixed at crypto setup (ADR-005 F1).
    return trusted_key(db, user_id)


def _writable_record(db: Session, user: User, record_id: str) -> Record:
    rec = db.get(Record, record_id)
    if rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    return rec


def _require_contact(db: Session, sharer: User, family_id: str, email: str) -> None:
    """Records can only be shared with the family's people: the owner with
    anyone on the people list, other members with the family's members
    (ADR-011)."""
    if not can_share_with(db, sharer, family_id, email):
        raise HTTPException(
            status_code=403,
            detail="Add them as a family member or trusted contact first.",
        )


def _out(db: Session, grant: ShareGrant) -> ShareOut:
    recipient = db.get(User, grant.recipient_user_id)
    key = _active_key(db, grant.recipient_user_id)
    return ShareOut(
        id=grant.id,
        recipient_email=recipient.email if recipient else "",
        record_id=grant.record_id,
        recipient_user_id=grant.recipient_user_id,
        field_scope=list(grant.field_scope or []),
        status=grant.status,
        expires_at=grant.expires_at,
        purpose=grant.purpose or "",
        attachment_scope=list(grant.attachment_scope or []),
        recipient_public_key=base64.b64encode(key.public_key).decode() if key else "",
    )


def _b64_wrap(value: str) -> bytes:
    try:
        return base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail="wrapped keys must be base64") from None


def _expired(expires_at: str | None) -> bool:
    try:
        return bool(expires_at) and date.fromisoformat(expires_at) < date.today()
    except ValueError:
        return False


@router.post("/records/{record_id}/share-recipient", response_model=RecipientOut)
def find_share_recipient(
    record_id: str,
    body: RecipientLookupIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecipientOut:
    """The recipient's public key, so the sharer's device can re-wrap DEKs.

    Tied to a record the caller can edit and rate limited, so it can't be used
    to probe which emails have Tijori accounts.
    """
    refuse_unless_review_pair(user, str(body.email))  # ADR-024
    rec = _writable_record(db, user, record_id)
    limiter.hit(f"share-lookup:{user.id}", LOOKUPS_PER_HOUR, window_seconds=3600)
    email = str(body.email).strip().lower()
    if email == user.email.lower():
        raise HTTPException(status_code=422, detail="You can't share with yourself.")
    _require_contact(db, user, rec.family_id, email)
    recipient = db.scalars(select(User).where(User.email == email)).first()
    key = _active_key(db, recipient.id) if recipient else None
    record_event(
        db, user.id, "share.lookup", {"record_id": record_id, "found": key is not None}
    )
    if recipient is None or recipient.status != "active" or key is None:
        raise HTTPException(
            status_code=404,
            detail="No Tijori account with this email. Ask them to sign up first.",
        )
    if recipient.id == user.id:
        raise HTTPException(status_code=422, detail="You can't share with yourself.")
    return RecipientOut(
        user_id=recipient.id,
        email=recipient.email,
        public_key=base64.b64encode(key.public_key).decode(),
    )


@router.post("/shares", response_model=ShareOut, status_code=201)
def create_share(
    body: ShareIn,
    request: Request,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ShareOut:
    # ADR-024: a review account shares only with review accounts.
    target = str(body.recipient_email) if body.recipient_email else None
    if target is None and body.recipient_user_id:
        target = getattr(db.get(User, body.recipient_user_id), "email", None)
    refuse_unless_review_pair(user, target)
    # ADR-015: refuse an unknown share notice before changing anything.
    if body.notice_version is not None and (
        body.notice_version not in consent_ledger.NOTICES["share_review"]
    ):
        raise HTTPException(status_code=422, detail="unknown share notice version")
    rec = _writable_record(db, user, body.record_id)
    if body.recipient_email:
        recipient = db.scalars(
            select(User).where(User.email == str(body.recipient_email).strip().lower())
        ).first()
    elif body.recipient_user_id:
        recipient = db.get(User, body.recipient_user_id)
    else:
        raise HTTPException(status_code=422, detail="choose who to share with")
    if recipient is None:
        raise HTTPException(status_code=404, detail="recipient not found")
    if recipient.id == user.id:
        raise HTTPException(status_code=422, detail="You can't share with yourself.")
    _require_contact(db, user, rec.family_id, recipient.email)
    if not body.field_scope:
        raise HTTPException(status_code=422, detail="choose at least one detail to share")
    if body.expires_at:
        try:
            if date.fromisoformat(body.expires_at) < date.today():
                raise HTTPException(status_code=422, detail="expiry is in the past")
        except ValueError:
            raise HTTPException(status_code=422, detail="expiry must be YYYY-MM-DD") from None

    recip_key = _active_key(db, recipient.id)
    if recip_key is None:
        raise HTTPException(
            status_code=409, detail="They need to finish setting up Tijori first."
        )

    fields = {f.field_key: f for f in rec.fields}
    unknown = [k for k in body.field_scope if k not in fields]
    if unknown:
        raise HTTPException(status_code=422, detail=f"not on this record: {', '.join(unknown)}")

    # Re-sharing with the same person updates their access instead of
    # creating a second grant.
    grant = db.scalars(
        select(ShareGrant).where(
            ShareGrant.record_id == rec.id,
            ShareGrant.recipient_user_id == recipient.id,
            ShareGrant.status == "active",
        )
    ).first()

    files = {
        a.id: a
        for a in db.scalars(
            select(RecordAttachment).where(RecordAttachment.record_id == rec.id)
        ).all()
    }
    # None: keep the files an existing share already covers.
    change_files = body.attachment_scope is not None
    if change_files:
        file_scope = list(dict.fromkeys(body.attachment_scope))
    else:
        file_scope = [f for f in (grant.attachment_scope if grant else []) or [] if f in files]
    if any(f not in files for f in file_scope):
        raise HTTPException(status_code=422, detail="a chosen file is not on this record")

    for key, f in fields.items():
        existing = db.scalars(
            select(WrappedDEK).where(
                WrappedDEK.crypto_id == f.crypto_id, WrappedDEK.user_key_id == recip_key.id
            )
        ).first()
        if key not in body.field_scope:
            # Narrowed scope: remove access to fields no longer shared.
            if existing is not None:
                db.delete(existing)
            continue
        wrapped_b64 = body.recipient_wrapped_deks.get(key)
        if not wrapped_b64:
            raise HTTPException(status_code=422, detail=f"missing wrapped key for {key}")
        try:
            wrapped = base64.b64decode(wrapped_b64, validate=True)
        except (binascii.Error, ValueError):
            raise HTTPException(status_code=422, detail="wrapped keys must be base64") from None
        if existing is not None:
            existing.wrapped_dek = wrapped
        else:
            db.add(WrappedDEK(crypto_id=f.crypto_id, user_key_id=recip_key.id, wrapped_dek=wrapped))

    # Files (ADR-013): the chosen ones get the recipient's wrapped keys, the
    # rest lose them.
    for file_id in files if change_files else ():
        existing_wrap = db.scalars(
            select(AttachmentWrap).where(
                AttachmentWrap.attachment_id == file_id,
                AttachmentWrap.user_key_id == recip_key.id,
            )
        ).first()
        if file_id not in file_scope:
            if existing_wrap is not None:
                db.delete(existing_wrap)
            continue
        wrap = body.recipient_attachment_wraps.get(file_id)
        if wrap is None:
            raise HTTPException(status_code=422, detail="missing wrapped key for a file")
        name_dek = _b64_wrap(wrap.name_wrapped_dek)
        content_dek = _b64_wrap(wrap.content_wrapped_dek)
        if existing_wrap is not None:
            existing_wrap.name_wrapped_dek = name_dek
            existing_wrap.content_wrapped_dek = content_dek
        else:
            db.add(
                AttachmentWrap(
                    attachment_id=file_id,
                    user_key_id=recip_key.id,
                    name_wrapped_dek=name_dek,
                    content_wrapped_dek=content_dek,
                )
            )

    is_new = grant is None
    if grant is None:
        grant = ShareGrant(record_id=rec.id, recipient_user_id=recipient.id, status="active")
        db.add(grant)
    grant.field_scope = list(body.field_scope)
    grant.attachment_scope = file_scope
    grant.expires_at = body.expires_at
    grant.purpose = body.purpose
    db.flush()
    # ADR-015: the share and its consent event are saved together.
    consent_ledger.share_event(
        db,
        sharer_id=user.id,
        sharer_email=user.email,
        recipient_id=recipient.id,
        recipient_email=recipient.email,
        grant_id=grant.id,
        category=rec.category,
        action="granted",
        affirmative_action="tapped_share",
        request=request,
        notice_version=body.notice_version,
    )
    db.commit()
    record_event(
        db, user.id, "share.create",
        {
            "grant_id": grant.id,
            "recipient": recipient.id,
            "scope": body.field_scope,
            "files": len(file_scope),
        },
    )
    if is_new:
        notify_user(db, recipient.id, "shared")
    return _out(db, grant)


@router.get("/records/{record_id}/shares", response_model=list[ShareOut])
def list_record_shares(
    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[ShareOut]:
    """Who this record is shared with (for people who can edit it)."""
    rec = _writable_record(db, user, record_id)
    grants = db.scalars(
        select(ShareGrant).where(ShareGrant.record_id == rec.id, ShareGrant.status == "active")
    ).all()
    return [_out(db, g) for g in grants if not _expired(g.expires_at)]


@router.delete("/shares/{grant_id}", status_code=200)
def revoke_share(
    grant_id: str,
    request: Request,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    grant = db.get(ShareGrant, grant_id)
    if grant is None:
        raise HTTPException(status_code=404, detail="not found")
    rec = db.get(Record, grant.record_id)
    if rec is None or not can_write_record(db, user, rec):
        raise HTTPException(status_code=404, detail="not found")

    recip_key = _active_key(db, grant.recipient_user_id)
    deleted = 0
    if recip_key:
        crypto_ids = select(RecordField.crypto_id).where(RecordField.record_id == rec.id)
        for wd in db.scalars(
            select(WrappedDEK).where(
                WrappedDEK.crypto_id.in_(crypto_ids), WrappedDEK.user_key_id == recip_key.id
            )
        ).all():
            db.delete(wd)
            deleted += 1
        deleted += drop_record_wraps(db, rec.id, [recip_key.id])
    grant.status = "revoked"
    grant.attachment_scope = []
    recipient = db.get(User, grant.recipient_user_id)
    consent_ledger.share_event(
        db,
        sharer_id=user.id,
        sharer_email=user.email,
        recipient_id=grant.recipient_user_id,
        recipient_email=recipient.email if recipient else None,
        grant_id=grant.id,
        category=rec.category,
        action="withdrawn",
        affirmative_action="tapped_revoke",
        request=request,
    )
    db.commit()
    record_event(db, user.id, "share.revoke", {"grant_id": grant_id, "deks_deleted": deleted})
    return {"revoked": True, "deks_deleted": deleted}


@router.get("/shares")
def shared_with_me(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    """Records other people have shared with me (active, not expired), with
    the family each comes from. Records from families I belong to are left
    out: they appear in that family's own space."""
    grants = db.scalars(
        select(ShareGrant).where(
            ShareGrant.recipient_user_id == user.id, ShareGrant.status == "active"
        )
    ).all()
    my_families = set(db.scalars(member_family_ids(user)))
    out = []
    for g in grants:
        if _expired(g.expires_at):
            continue
        rec = db.get(Record, g.record_id)
        if rec is None or rec.family_id in my_families:
            continue
        owner = db.get(User, rec.owner_user_id)
        family = db.get(Family, rec.family_id)
        out.append(
            {
                "id": g.id,
                "record_id": g.record_id,
                "family_id": rec.family_id,
                "family_name": family.name_meta if family else "",
                "category": rec.category,
                "subtype_meta": rec.subtype_meta,
                "title_meta": rec.title_meta,
                "shared_by": owner.display_name or owner.email if owner else "",
                "field_scope": g.field_scope,
                "expires_at": g.expires_at,
            }
        )
    return out
