"""Zero-knowledge records, links, activities, continuity (R2, R8, R9, R10, R11)."""



from __future__ import annotations





import base64





from fastapi import APIRouter, Depends, HTTPException, Response, status



from sqlalchemy import select



from sqlalchemy.orm import Session



from app.api.deps import get_current_user



from app.core.db import get_db



from app.models import (



    ContinuityInstruction,



    ObjectCrypto,



    Record,



    RecordField,



    RecordLink,



    User,



    WrappedDEK,



    UserKey,



)



from app.schemas import (






    ContinuityIn,



    LinkIn,



    LinkOut,



    RecordFieldOut,



    RecordIn,



    RecordOut,



)



from app.services.account_deletion import delete_records



from app.services.audit import record_event



from app.services.authz import (



    can_read_record,



    can_add_records,
    can_write_record,



    owns_record,
    readable_field_scope,
    readable_record_ids,
    require_family_view,
    require_membership,



)



from app.services import plans
from app.services.categories import CATEGORY_IDS
from app.services.keys import require_trusted_key, trusted_key





router = APIRouter()





def _owner_key(db: Session, user_id: str) -> UserKey:
    # Only the key fixed at crypto setup (ADR-005 F1).
    return require_trusted_key(db, user_id)





def insert_encrypted_fields(db: Session, rec: Record, fields, key: UserKey) -> None:
    """Persist client-sealed fields for `rec`. The server never sees plaintext."""
    for f in fields:
        crypto = ObjectCrypto(nonce=base64.b64decode(f.nonce), key_version=f.key_version)
        db.add(crypto)
        db.flush()
        db.add(
            RecordField(
                record_id=rec.id,
                field_key=f.field_key,
                ciphertext=base64.b64decode(f.ciphertext),
                crypto_id=crypto.id,
            )
        )
        db.add(
            WrappedDEK(
                crypto_id=crypto.id,
                user_key_id=key.id,
                wrapped_dek=base64.b64decode(f.wrapped_dek),
                key_version=f.key_version,
            )
        )



@router.post("/records", response_model=RecordOut, status_code=201)



def create_record(



    body: RecordIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)



) -> RecordOut:



    if body.category not in CATEGORY_IDS:



        raise HTTPException(status_code=422, detail="unknown category")



    require_membership(db, user, body.family_id)
    # Owners and members add records; viewers and guests don't (ADR-011).
    if not can_add_records(db, user, body.family_id):
        raise HTTPException(
            status_code=403, detail="You can't add records to this family."
        )
    plans.check_new_record(db, body.family_id, body.category)

    key = _owner_key(db, user.id)
    if body.id is not None and db.get(Record, body.id) is not None:
        raise HTTPException(status_code=409, detail="A record with this ID already exists.")
    rec = Record(



        family_id=body.family_id,



        category=body.category,



        subtype_meta=body.subtype_meta,



        title_meta=body.title_meta,



        owner_user_id=user.id,



    )



    db.add(rec)



    if body.id is not None:
        rec.id = body.id
    db.flush()
    insert_encrypted_fields(db, rec, body.fields, key)

    db.commit()



    record_event(db, user.id, "record.create", {"record_id": rec.id, "category": rec.category})



    return _serialize(db, user, rec)





@router.get("/records/{record_id}", response_model=RecordOut)



def get_record(



    record_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)



) -> RecordOut:



    rec = db.get(Record, record_id)



    if rec is None or not can_read_record(db, user, rec):



        raise HTTPException(status_code=404, detail="not found")



    return _serialize(db, user, rec)





@router.delete(
    "/records/{record_id}", status_code=status.HTTP_204_NO_CONTENT, response_class=Response
)
def delete_record(
    record_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """Permanently delete a record and everything tied to it: encrypted
    fields and keys, files, tasks and evidence, instruction, plans,
    continuity notes, links and shares. Only the owner may do this; people it
    was shared with lose access at once."""
    rec = db.get(Record, record_id)
    if rec is None or not can_read_record(db, user, rec):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="record not found")
    if not can_write_record(db, user, rec):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only the record's owner can delete it",
        )
    family_id, category = rec.family_id, rec.category
    db.expunge(rec)  # deleted below with bulk statements
    delete_records(db, [record_id])
    db.commit()
    # Ids and category only: never content.
    record_event(
        db,
        user.id,
        "record.delete",
        {"record_id": record_id, "family_id": family_id, "category": category},
    )
    return Response(status_code=status.HTTP_204_NO_CONTENT)



@router.get("/families/{family_id}/records", response_model=list[RecordOut])



def list_records(



    family_id: str,



    category: str | None = None,



    user: User = Depends(get_current_user),



    db: Session = Depends(get_db),



) -> list[RecordOut]:



    # Members, and guests on the family's people list (ADR-003). Either way
    # only their own records plus those shared with them — not every record
    # in the family.
    require_family_view(db, user, family_id)
    q = select(Record).where(Record.id.in_(readable_record_ids(db, user, family_id)))



    if category:



        q = q.where(Record.category == category)



    view_only = plans.view_only_ids(db, family_id)
    return [
        _serialize(db, user, r, view_only)
        for r in db.scalars(q) if can_read_record(db, user, r)
    ]





@router.post("/records/{record_id}/continuity", status_code=201)



def add_continuity(



    record_id: str,



    body: ContinuityIn,



    user: User = Depends(get_current_user),



    db: Session = Depends(get_db),



) -> dict:



    rec = db.get(Record, record_id)



    if rec is None or not can_write_record(db, user, rec):



        raise HTTPException(status_code=404, detail="not found")



    crypto = ObjectCrypto(nonce=base64.b64decode(body.nonce))



    db.add(crypto)



    db.flush()



    ci = ContinuityInstruction(



        record_id=rec.id,



        trigger=body.trigger,



        ciphertext=base64.b64decode(body.ciphertext),



        crypto_id=crypto.id,



        helper_meta=body.helper_meta,



    )



    db.add(ci)



    # Owner's wrapped DEK so they can decrypt their own instruction later.



    key = _owner_key(db, user.id)



    db.add(



        WrappedDEK(



            crypto_id=crypto.id, user_key_id=key.id, wrapped_dek=base64.b64decode(body.wrapped_dek)



        )



    )



    db.commit()



    record_event(db, user.id, "continuity.create", {"record_id": rec.id, "trigger": body.trigger})



    return {"id": ci.id}





def _serialize(
    db: Session, user: User, rec: Record, view_only: set[str] | None = None
) -> RecordOut:
    """[view_only]: the family's records outside its plan, when the caller
    already has them (a list); otherwise worked out for this record."""
    if view_only is None:
        view_only = plans.view_only_ids(db, rec.family_id)



    scope = readable_field_scope(db, user, rec)  # None = all; set = restricted



    key = trusted_key(db, user.id)



    out_fields: list[RecordFieldOut] = []



    for f in rec.fields:



        if scope is not None and f.field_key not in scope:



            continue



        crypto = db.get(ObjectCrypto, f.crypto_id)



        wrapped = None



        if key:



            wd = db.scalars(



                select(WrappedDEK).where(



                    WrappedDEK.crypto_id == f.crypto_id, WrappedDEK.user_key_id == key.id



                )



            ).first()



            wrapped = base64.b64encode(wd.wrapped_dek).decode() if wd else None



        out_fields.append(



            RecordFieldOut(



                field_key=f.field_key,



                ciphertext=base64.b64encode(f.ciphertext).decode(),



                nonce=base64.b64encode(crypto.nonce).decode(),



                wrapped_dek=wrapped,



                key_version=crypto.key_version,



            )



        )



    return RecordOut(



        id=rec.id,



        family_id=rec.family_id,



        category=rec.category,



        subtype_meta=rec.subtype_meta,



        title_meta=rec.title_meta,



        owner_user_id=rec.owner_user_id,
        owner_name=_owner_name(db, user, rec),
        owner_public_key=_owner_public_key(db, rec),
        fields=out_fields,
        view_only=rec.id in view_only,
    )


def _owner_public_key(db: Session, rec: Record) -> str:
    owner_key = trusted_key(db, rec.owner_user_id)
    return base64.b64encode(owner_key.public_key).decode() if owner_key else ""


def _owner_name(db: Session, user: User, rec: Record) -> str:
    """Who shared it, for records owned by someone else."""
    if rec.owner_user_id == user.id:
        return ""
    owner = db.get(User, rec.owner_user_id)
    return (owner.display_name or owner.email) if owner else ""





# =============================================================================

# Cross-category record linking

# =============================================================================





@router.post(

    "/records/{record_id}/links",

    response_model=LinkOut,

    status_code=status.HTTP_201_CREATED,

)

def create_record_link(

    record_id: str,

    body: LinkIn,

    user: User = Depends(get_current_user),

    db: Session = Depends(get_db),

) -> LinkOut:

    """

    Create a directional relationship between two records.



    Example:

        Property -> financed_by -> Home Loan



    Records may belong to different categories but must belong

    to the same family.

    """



    source = db.get(Record, record_id)



    if source is None:

        raise HTTPException(

            status_code=status.HTTP_404_NOT_FOUND,

            detail="source record not found",

        )



    if not can_write_record(db, user, source):

        raise HTTPException(

            status_code=status.HTTP_403_FORBIDDEN,

            detail="forbidden",

        )



    target = db.get(Record, body.to_record)



    if target is None:

        raise HTTPException(

            status_code=status.HTTP_404_NOT_FOUND,

            detail="target record not found",

        )



    if not can_read_record(db, user, target):

        raise HTTPException(

            status_code=status.HTTP_403_FORBIDDEN,

            detail="target record not accessible",

        )



    if source.family_id != target.family_id:

        raise HTTPException(

            status_code=status.HTTP_400_BAD_REQUEST,

            detail="records from different families cannot currently be linked",

        )



    if source.id == target.id:

        raise HTTPException(

            status_code=status.HTTP_400_BAD_REQUEST,

            detail="record cannot link to itself",

        )
    plans.check_new_link(db, source, target)



    relationship = body.relationship.strip().lower()



    if not relationship:

        raise HTTPException(

            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,

            detail="relationship is required",

        )



    existing = db.scalars(

        select(RecordLink).where(

            RecordLink.from_record == source.id,

            RecordLink.to_record == target.id,

            RecordLink.topic == relationship,

        )

    ).first()



    if existing is not None:

        raise HTTPException(

            status_code=status.HTTP_409_CONFLICT,

            detail="relationship already exists",

        )



    link = RecordLink(

        from_record=source.id,

        to_record=target.id,

        topic=relationship,

    )



    db.add(link)

    db.commit()

    db.refresh(link)



    record_event(

        db,

        user.id,

        "record.link.create",

        {

            "link_id": link.id,

            "from_record": source.id,

            "to_record": target.id,

            "relationship": relationship,

        },

    )



    return LinkOut(

        id=link.id,

        from_record=link.from_record,

        to_record=link.to_record,

        relationship=link.topic,

    )





@router.get(

    "/records/{record_id}/links",

    response_model=list[LinkOut],

)

def list_record_links(

    record_id: str,

    user: User = Depends(get_current_user),

    db: Session = Depends(get_db),

) -> list[LinkOut]:

    """

    Return relationships where this record appears on either side.

    """



    record = db.get(Record, record_id)



    if record is None or not can_read_record(db, user, record):

        raise HTTPException(

            status_code=status.HTTP_404_NOT_FOUND,

            detail="record not found",

        )



    links = db.scalars(

        select(RecordLink).where(

            (RecordLink.from_record == record_id)

            | (RecordLink.to_record == record_id)

        )

    ).all()



    output: list[LinkOut] = []



    for link in links:

        other_id = (

            link.to_record

            if link.from_record == record_id

            else link.from_record

        )



        other = db.get(Record, other_id)



        if other is None or not can_read_record(db, user, other):

            continue



        output.append(

            LinkOut(

                id=link.id,

                from_record=link.from_record,

                to_record=link.to_record,

                relationship=link.topic,

            )

        )



    return output





@router.get(
    "/families/{family_id}/links",
    response_model=list[LinkOut],
)
def list_family_links(
    family_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[LinkOut]:
    """All links between records of a family, in one call (readiness scoring)."""
    require_membership(db, user, family_id)
    # Only links between records this user can read.
    record_ids = readable_record_ids(db, user, family_id)
    links = db.scalars(
        select(RecordLink).where(
            RecordLink.from_record.in_(record_ids),
            RecordLink.to_record.in_(record_ids),
        )
    ).all()
    return [
        LinkOut(
            id=link.id,
            from_record=link.from_record,
            to_record=link.to_record,
            relationship=link.topic,
        )
        for link in links
    ]



@router.delete(
    "/records/{record_id}/links/{link_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    response_class=Response,
)
def delete_record_link(
    record_id: str,
    link_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """
    Remove an existing relationship.
    """

    record = db.get(Record, record_id)

    if record is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="record not found",
        )

    if not can_write_record(db, user, record):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="forbidden",
        )

    link = db.get(RecordLink, link_id)

    if link is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="link not found",
        )

    if link.from_record != record_id and link.to_record != record_id:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="link does not belong to record",
        )

    db.delete(link)
    db.commit()

    record_event(
        db,
        user.id,
        "record.link.delete",
        {
            "link_id": link_id,
            "record_id": record_id,
        },
    )

    return Response(
        status_code=status.HTTP_204_NO_CONTENT,
    )



@router.get(

    "/records/{record_id}/link-candidates",

)

def link_candidates(

    record_id: str,

    user: User = Depends(get_current_user),

    db: Session = Depends(get_db),

) -> list[dict]:

    """

    Return other accessible records in the same family that may

    be linked to this record.

    """



    source = db.get(Record, record_id)



    if source is None or not can_read_record(db, user, source):

        raise HTTPException(

            status_code=status.HTTP_404_NOT_FOUND,

            detail="record not found",

        )



    candidates = db.scalars(

        select(Record).where(

            Record.family_id == source.family_id,

            Record.id != source.id,

        )

    ).all()



    result: list[dict] = []



    for candidate in candidates:

        if not owns_record(db, user, candidate):

            continue



        result.append(

            {

                "id": candidate.id,

                "category": candidate.category,

                "subtype_meta": candidate.subtype_meta,

                "title_meta": candidate.title_meta,

            }

        )



    return result
