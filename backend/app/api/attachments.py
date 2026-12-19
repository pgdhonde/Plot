"""Encrypted attachments and in-place field updates for records.

The device encrypts both the file name and the file content before upload;
the server stores ciphertext plus MIME type and size. Text recognition (e.g.
reading a bill) happens on the device, never here.

Share recipients (ADR-013) can list and download only the files their share
covers, each with the DEKs wrapped to them; they can't add or delete files.
"""
from __future__ import annotations

import base64
import binascii

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.api.records import _owner_key, _serialize, insert_encrypted_fields
from app.core.config import get_settings
from app.core.db import get_db
from app.models import (
    AttachmentWrap,
    ObjectCrypto,
    Record,
    RecordAttachment,
    RecordField,
    ShareGrant,
    User,
    WrappedDEK,
)
from app.schemas import (
    ATTACHMENT_KINDS,
    AttachmentContentOut,
    AttachmentIn,
    AttachmentOut,
    AttachmentShareWrapsIn,
    FieldsUpsertIn,
    RecordOut,
    RecordUpdateIn,
    Sealed,
)
from app.services import plans, stream_files
from app.services.attachment_shares import drop_wraps_for_attachments
from app.services.audit import record_event
from app.services.authz import _active_grant, can_write_record, readable_field_scope
from app.services.keys import trusted_key

router = APIRouter()
settings = get_settings()

# Files a partner may deliver (ADR-017), unchanged by ADR-020.
PARTNER_MIME_TYPES = {
    "image/jpeg",
    "image/png",
    "image/webp",
    "image/heic",
    "application/pdf",
    # Voice notes (AAC in an .m4a container).
    "audio/mp4",
}

# Files people add themselves. The content is encrypted, so the type can't
# be checked here: the app checks Office, CSV and text files before
# encrypting them (ADR-020).
ALLOWED_MIME_TYPES = PARTNER_MIME_TYPES | {
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    "text/csv",
    "text/plain",
}
# AES-GCM adds a 16-byte tag to the plaintext.
_GCM_TAG = 16


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def _decode(value: str, what: str) -> bytes:
    try:
        return base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail=f"{what} must be base64") from None


def _record_for_family_member(db: Session, user: User, record_id: str) -> Record:
    """The record, for its owner only (adding and deleting files)."""
    rec = db.get(Record, record_id)
    if rec is None or readable_field_scope(db, user, rec) is not None:
        raise HTTPException(status_code=404, detail="not found")
    return rec


def _shared_wraps(db: Session, user: User, record_id: str) -> dict[str, AttachmentWrap]:
    """For a share recipient: the record's shared files, with the DEKs
    wrapped to them, by file id. 404 when nothing on it is shared with them.
    """
    rec = db.get(Record, record_id)
    grant = _active_grant(db, user, rec) if rec is not None else None
    key = trusted_key(db, user.id)
    if grant is None or key is None:
        raise HTTPException(status_code=404, detail="not found")
    scope = list(grant.attachment_scope or [])
    if not scope:
        return {}
    wraps = db.scalars(
        select(AttachmentWrap)
        .join(RecordAttachment, RecordAttachment.id == AttachmentWrap.attachment_id)
        .where(
            RecordAttachment.record_id == record_id,
            AttachmentWrap.attachment_id.in_(scope),
            AttachmentWrap.user_key_id == key.id,
        )
    ).all()
    return {w.attachment_id: w for w in wraps}


def _is_owner(db: Session, user: User, record_id: str) -> bool:
    rec = db.get(Record, record_id)
    return rec is not None and readable_field_scope(db, user, rec) is None


def _writable_record(db: Session, user: User, record_id: str) -> Record:
    rec = _record_for_family_member(db, user, record_id)
    if not can_write_record(db, user, rec):
        raise HTTPException(status_code=403, detail="forbidden")
    return rec


def _out(a: RecordAttachment, wrap: AttachmentWrap | None = None) -> AttachmentOut:
    """[wrap]: a share recipient's copy of the DEKs, used instead of the
    owner's."""
    return AttachmentOut(
        id=a.id,
        record_id=a.record_id,
        kind=a.kind,
        mime_type=a.mime_type,
        size_bytes=a.size_bytes,
        name=Sealed(
            ciphertext=_b64(a.name_ciphertext),
            nonce=_b64(a.name_nonce),
            wrapped_dek=_b64(wrap.name_wrapped_dek if wrap else a.name_wrapped_dek),
        ),
        content_wrapped_dek=_b64(wrap.content_wrapped_dek if wrap else a.content_wrapped_dek),
        key_version=a.key_version,
        created_at=a.created_at.isoformat(),
        **_stream_fields(a),
    )


def _stream_fields(a: RecordAttachment) -> dict:
    if a.content_format != "stream-v1":
        return {}
    return {
        "content_format": a.content_format,
        "chunk_size": a.chunk_size,
        "chunk_count": a.chunk_count,
        "stream_header": _b64(a.stream_header or b""),
    }


@router.post("/records/{record_id}/attachments", response_model=AttachmentOut, status_code=201)
def upload_attachment(
    record_id: str,
    body: AttachmentIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> AttachmentOut:
    rec = _writable_record(db, user, record_id)
    if body.kind not in ATTACHMENT_KINDS:
        raise HTTPException(status_code=422, detail="unknown attachment kind")
    if body.mime_type not in ALLOWED_MIME_TYPES:
        raise HTTPException(status_code=415, detail="only images and PDFs can be attached")

    content = _decode(body.content.ciphertext, "content")
    if len(content) > settings.attachment_max_bytes + _GCM_TAG:
        raise HTTPException(status_code=413, detail="file too large")
    # The declared size must match the ciphertext, so the UI can trust it.
    if len(content) != body.size_bytes + _GCM_TAG:
        raise HTTPException(status_code=422, detail="size does not match content")
    plans.check_upload(db, rec, body.size_bytes)
    name = _decode(body.name.ciphertext, "name")
    if len(name) > 1024:
        raise HTTPException(status_code=422, detail="file name too long")

    if body.id is not None and db.get(RecordAttachment, body.id) is not None:
        raise HTTPException(status_code=409, detail="A file with this ID already exists.")
    attachment = RecordAttachment(
        record_id=rec.id,
        uploaded_by=user.id,
        kind=body.kind,
        mime_type=body.mime_type,
        size_bytes=body.size_bytes,
        name_ciphertext=name,
        name_nonce=_decode(body.name.nonce, "nonce"),
        name_wrapped_dek=_decode(body.name.wrapped_dek, "wrapped_dek"),
        content_ciphertext=content,
        content_nonce=_decode(body.content.nonce, "nonce"),
        content_wrapped_dek=_decode(body.content.wrapped_dek, "wrapped_dek"),
        key_version=body.key_version,
    )
    if body.id is not None:
        attachment.id = body.id
    db.add(attachment)
    db.commit()
    record_event(
        db,
        user.id,
        "attachment.upload",
        {
            "record_id": rec.id,
            "attachment_id": attachment.id,
            "kind": body.kind,
            "size_bytes": body.size_bytes,
        },
    )
    return _out(attachment)


@router.get("/records/{record_id}/attachments", response_model=list[AttachmentOut])
def list_attachments(
    record_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> list[AttachmentOut]:
    if not _is_owner(db, user, record_id):
        wraps = _shared_wraps(db, user, record_id)
        items = db.scalars(
            select(RecordAttachment)
            .where(RecordAttachment.id.in_(list(wraps)))
            .order_by(RecordAttachment.created_at.desc())
        ).all() if wraps else []
        return [_out(a, wraps[a.id]) for a in items]
    rec = _record_for_family_member(db, user, record_id)
    items = db.scalars(
        select(RecordAttachment)
        .where(RecordAttachment.record_id == rec.id)
        .order_by(RecordAttachment.created_at.desc())
    ).all()
    return [_out(a) for a in items]


@router.get("/attachments/{attachment_id}/content", response_model=AttachmentContentOut)
def download_attachment(
    attachment_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> AttachmentContentOut:
    a = db.get(RecordAttachment, attachment_id)
    if a is None:
        raise HTTPException(status_code=404, detail="not found")
    wrap = None
    if not _is_owner(db, user, a.record_id):
        wrap = _shared_wraps(db, user, a.record_id).get(a.id)
        if wrap is None:
            raise HTTPException(status_code=404, detail="not found")
    record_event(
        db,
        user.id,
        "attachment.download",
        {"attachment_id": a.id, "record_id": a.record_id, "shared": wrap is not None},
    )
    wrapped_dek = _b64(wrap.content_wrapped_dek if wrap else a.content_wrapped_dek)
    if a.content_format == "stream-v1":
        return AttachmentContentOut(
            id=a.id, key_version=a.key_version, content_wrapped_dek=wrapped_dek,
            **_stream_fields(a),
        )
    return AttachmentContentOut(
        id=a.id,
        content=Sealed(
            ciphertext=_b64(a.content_ciphertext),
            nonce=_b64(a.content_nonce),
            wrapped_dek=wrapped_dek,
        ),
        key_version=a.key_version,
        content_wrapped_dek=wrapped_dek,
    )


@router.delete("/attachments/{attachment_id}", status_code=204, response_class=Response)
def delete_attachment(
    attachment_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    a = db.get(RecordAttachment, attachment_id)
    if a is None:
        raise HTTPException(status_code=404, detail="not found")
    _writable_record(db, user, a.record_id)
    record_id = a.record_id
    drop_wraps_for_attachments(db, [a.id])
    stream_files.queue_attachment_chunks(db, [a.id])
    for grant in db.scalars(
        select(ShareGrant).where(ShareGrant.record_id == record_id)
    ).all():
        if a.id in (grant.attachment_scope or []):
            grant.attachment_scope = [f for f in grant.attachment_scope if f != a.id]
    db.delete(a)
    db.commit()
    stream_files.remove_queued(db, limit=20)
    record_event(
        db, user.id, "attachment.delete", {"attachment_id": attachment_id, "record_id": record_id}
    )
    return Response(status_code=204)


@router.post("/attachments/{attachment_id}/share-wraps", status_code=204, response_class=Response)
def share_new_attachment(
    attachment_id: str,
    body: AttachmentShareWrapsIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """Share a newly added file with people the record is already shared
    with (ADR-013 decision 2b). The owner's device sends the file's DEKs
    re-wrapped to each recipient."""
    a = db.get(RecordAttachment, attachment_id)
    if a is None:
        raise HTTPException(status_code=404, detail="not found")
    _writable_record(db, user, a.record_id)
    shared = 0
    for item in body.wraps:
        grant = db.get(ShareGrant, item.grant_id)
        if grant is None or grant.record_id != a.record_id or grant.status != "active":
            raise HTTPException(status_code=422, detail="not a share of this record")
        key = trusted_key(db, grant.recipient_user_id)
        if key is None:
            continue
        name_dek = _decode(item.name_wrapped_dek, "wrapped_dek")
        content_dek = _decode(item.content_wrapped_dek, "wrapped_dek")
        wrap = db.scalars(
            select(AttachmentWrap).where(
                AttachmentWrap.attachment_id == a.id, AttachmentWrap.user_key_id == key.id
            )
        ).first()
        if wrap is None:
            db.add(
                AttachmentWrap(
                    attachment_id=a.id,
                    user_key_id=key.id,
                    name_wrapped_dek=name_dek,
                    content_wrapped_dek=content_dek,
                )
            )
        else:
            wrap.name_wrapped_dek = name_dek
            wrap.content_wrapped_dek = content_dek
        scope = list(grant.attachment_scope or [])
        if a.id not in scope:
            grant.attachment_scope = [*scope, a.id]
        shared += 1
    db.commit()
    record_event(
        db,
        user.id,
        "attachment.share",
        {"attachment_id": a.id, "record_id": a.record_id, "shares": shared},
    )
    return Response(status_code=204)


@router.post("/records/{record_id}/fields", response_model=RecordOut)
def upsert_fields(
    record_id: str,
    body: FieldsUpsertIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecordOut:
    """Add, replace or remove encrypted fields on an existing record.

    A replaced field gets a fresh DEK, so any share grant on the old value
    stops covering it (the recipient must be re-granted). A removed field's
    ciphertext and every wrapped copy of its DEK are deleted.
    """
    rec = _writable_record(db, user, record_id)
    plans.check_record_writable(db, rec)
    key = _owner_key(db, user.id)
    keys = {f.field_key for f in body.fields}
    removed = set(body.remove_field_keys) - keys
    if not keys and not removed:
        raise HTTPException(status_code=422, detail="nothing to update")
    old = db.scalars(
        select(RecordField).where(
            RecordField.record_id == rec.id, RecordField.field_key.in_(keys | removed)
        )
    ).all()
    cryptos = []
    for field in old:
        for wrapped in db.scalars(
            select(WrappedDEK).where(WrappedDEK.crypto_id == field.crypto_id)
        ).all():
            db.delete(wrapped)
        crypto = db.get(ObjectCrypto, field.crypto_id)
        db.delete(field)
        if crypto is not None:
            cryptos.append(crypto)
    # The field and its wrapped keys point at the crypto row: they go first.
    db.flush()
    for crypto in cryptos:
        db.delete(crypto)
    db.flush()
    insert_encrypted_fields(db, rec, body.fields, key)
    db.commit()
    record_event(
        db,
        user.id,
        "record.fields_updated",
        {
            "record_id": rec.id,
            "field_keys": sorted(keys),
            "removed_field_keys": sorted(removed),
            "replaced": len(old),
        },
    )
    return _serialize(db, user, rec)


@router.patch("/records/{record_id}", response_model=RecordOut)
def update_record(
    record_id: str,
    body: RecordUpdateIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecordOut:
    """Rename a record or change its type (plaintext labels only)."""
    rec = _writable_record(db, user, record_id)
    plans.check_record_writable(db, rec)
    if body.title_meta is not None:
        rec.title_meta = body.title_meta.strip()
    if body.subtype_meta is not None:
        rec.subtype_meta = body.subtype_meta.strip()
    db.commit()
    record_event(db, user.id, "record.updated", {"record_id": rec.id})
    return _serialize(db, user, rec)
