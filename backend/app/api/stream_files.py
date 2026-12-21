"""Stream files: upload in chunks, download by chunk (ADR-023).

The device encrypts each 1 MiB chunk ("Tijori stream v1") before it leaves
the device; the server stores the encrypted chunks and never sees a key or
readable content. Upload:

    POST   /records/{id}/attachments/uploads       start (checks everything)
    GET    /attachments/uploads/{upload_id}         chunks received (resume)
    PUT    /attachments/uploads/{upload_id}/chunks/{n}   raw bytes
    POST   /attachments/uploads/{upload_id}/complete     the file appears
    DELETE /attachments/uploads/{upload_id}         cancel

Download: GET /attachments/{id}/chunks/{n}, with the same access rules as
the whole-file download (owner's family, or a share covering the file).

Switched by TIJORI_STREAM_FILES (off: 404) and limited to the categories in
TIJORI_STREAM_FILE_CATEGORIES.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.api.attachments import (
    ALLOWED_MIME_TYPES,
    _decode,
    _is_owner,
    _out,
    _shared_wraps,
    _writable_record,
)
from app.api.deps import get_current_user
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import RecordAttachment, UploadSession, UploadSessionChunk, User
from app.schemas import ATTACHMENT_KINDS, AttachmentOut, StreamUploadIn, StreamUploadOut
from app.services import plans, stream_files
from app.services.audit import record_event
from app.services.file_store import get_store, new_storage_key

router = APIRouter()
settings = get_settings()

CHUNK_SIZE = 1 << 20
HEADER_LENGTH = 45
TAG = 16
_MAGIC = b"TJS1"


def _require_on() -> None:
    if not stream_files.enabled():
        raise HTTPException(status_code=404, detail="not found")


def chunk_count(size: int) -> int:
    return 1 if size == 0 else (size + CHUNK_SIZE - 1) // CHUNK_SIZE


def cipher_length(size: int, index: int) -> int:
    count = chunk_count(size)
    plain = CHUNK_SIZE if index < count - 1 else size - index * CHUNK_SIZE
    return plain + TAG


def parse_header(value: str) -> bytes:
    """A base64 Tijori stream v1 header. The server can't check its random
    parts, only its shape."""
    header = _decode(value, "stream_header")
    if len(header) != HEADER_LENGTH or header[:4] != _MAGIC or header[4] != 1 or header[5] != 20:
        raise HTTPException(status_code=422, detail="not a Tijori stream v1 header")
    return header


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(t: datetime) -> datetime:
    return t if t.tzinfo else t.replace(tzinfo=timezone.utc)


def _session(db: Session, user: User, upload_id: str) -> UploadSession:
    """The caller's own, unexpired upload. Anyone else's looks missing."""
    s = db.get(UploadSession, upload_id)
    if s is None or s.user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    if _aware(s.expires_at) <= _now():
        raise HTTPException(status_code=410, detail="upload expired")
    # Still allowed to add files to the record (family role, plan).
    _writable_record(db, user, s.record_id)
    return s


def _received(db: Session, s: UploadSession) -> list[int]:
    return sorted(db.scalars(
        select(UploadSessionChunk.chunk_index).where(UploadSessionChunk.session_id == s.id)
    ))


def _session_out(db: Session, s: UploadSession) -> StreamUploadOut:
    return StreamUploadOut(
        upload_id=s.id,
        attachment_id=s.attachment_id,
        chunk_size=s.chunk_size,
        chunk_count=s.chunk_count,
        received=_received(db, s),
        expires_at=_aware(s.expires_at).isoformat(),
    )


@router.post(
    "/records/{record_id}/attachments/uploads",
    response_model=StreamUploadOut,
    status_code=201,
    dependencies=[Depends(_require_on)],
)
def start_upload(
    record_id: str,
    body: StreamUploadIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> StreamUploadOut:
    rec = _writable_record(db, user, record_id)
    if not stream_files.category_allowed(rec.category):
        raise HTTPException(status_code=409, detail="chunked files are not on for this category")
    if body.kind not in ATTACHMENT_KINDS:
        raise HTTPException(status_code=422, detail="unknown attachment kind")
    if body.mime_type not in ALLOWED_MIME_TYPES:
        raise HTTPException(status_code=415, detail="this file type can't be attached")
    if body.chunk_size != CHUNK_SIZE:
        raise HTTPException(status_code=422, detail="unsupported chunk size")
    if body.size_bytes > stream_files.max_file_bytes():
        raise HTTPException(status_code=413, detail="file too large")
    header = parse_header(body.stream_header)
    name = _decode(body.name.ciphertext, "name")
    if len(name) > 1024:
        raise HTTPException(status_code=422, detail="file name too long")
    plans.check_upload(db, rec, body.size_bytes)

    existing = db.scalars(
        select(UploadSession).where(UploadSession.attachment_id == body.id)
    ).first()
    if existing is not None:
        # Starting again after a lost answer: the same upload, if it is the
        # same file from the same person.
        if (existing.user_id != user.id or existing.record_id != rec.id
                or existing.size_bytes != body.size_bytes or existing.stream_header != header):
            raise HTTPException(status_code=409, detail="A file with this ID already exists.")
        return _session_out(db, _session(db, user, existing.id))
    if db.get(RecordAttachment, body.id) is not None:
        raise HTTPException(status_code=409, detail="A file with this ID already exists.")

    s = UploadSession(
        user_id=user.id,
        record_id=rec.id,
        attachment_id=body.id,
        storage_key=new_storage_key(),
        kind=body.kind,
        mime_type=body.mime_type,
        size_bytes=body.size_bytes,
        chunk_size=CHUNK_SIZE,
        chunk_count=chunk_count(body.size_bytes),
        name_ciphertext=name,
        name_nonce=_decode(body.name.nonce, "nonce"),
        name_wrapped_dek=_decode(body.name.wrapped_dek, "wrapped_dek"),
        content_wrapped_dek=_decode(body.content_wrapped_dek, "wrapped_dek"),
        stream_header=header,
        key_version=body.key_version,
        expires_at=_now() + timedelta(hours=settings.stream_upload_hours),
    )
    db.add(s)
    db.commit()
    record_event(
        db, user.id, "attachment.upload_started",
        {"record_id": rec.id, "attachment_id": body.id, "size_bytes": body.size_bytes,
         "chunks": s.chunk_count},
    )
    return _session_out(db, s)


@router.get(
    "/attachments/uploads/{upload_id}",
    response_model=StreamUploadOut,
    dependencies=[Depends(_require_on)],
)
def upload_status(
    upload_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> StreamUploadOut:
    return _session_out(db, _session(db, user, upload_id))


async def _chunk_body(request: Request) -> bytes:
    """The raw chunk, read with a hard cap so a huge body is never held."""
    limit = CHUNK_SIZE + TAG
    declared = request.headers.get("content-length")
    if declared is not None and (not declared.isdigit() or int(declared) > limit):
        raise HTTPException(status_code=413, detail="chunk too large")
    data = bytearray()
    async for part in request.stream():
        data.extend(part)
        if len(data) > limit:
            raise HTTPException(status_code=413, detail="chunk too large")
    return bytes(data)


@router.put(
    "/attachments/uploads/{upload_id}/chunks/{index}",
    status_code=204,
    response_class=Response,
    dependencies=[Depends(_require_on)],
)
def put_chunk(
    upload_id: str,
    index: int,
    data: bytes = Depends(_chunk_body),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    limiter.hit(f"stream-chunk:{user.id}", settings.stream_chunks_per_minute)
    s = _session(db, user, upload_id)
    if not 0 <= index < s.chunk_count:
        raise HTTPException(status_code=422, detail="no such chunk")
    if len(data) != cipher_length(s.size_bytes, index):
        raise HTTPException(status_code=422, detail="wrong chunk length")
    get_store().put(db, s.storage_key, index, data)
    if db.get(UploadSessionChunk, (s.id, index)) is None:
        db.add(UploadSessionChunk(session_id=s.id, chunk_index=index))
    try:
        db.commit()
    except IntegrityError:
        # The same chunk arrived twice at once: one of them is enough.
        db.rollback()
    return Response(status_code=204)


@router.post(
    "/attachments/uploads/{upload_id}/complete",
    response_model=AttachmentOut,
    status_code=201,
    dependencies=[Depends(_require_on)],
)
def complete_upload(
    upload_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> AttachmentOut:
    s = _session(db, user, upload_id)
    missing = sorted(set(range(s.chunk_count)) - set(_received(db, s)))
    if missing:
        raise HTTPException(status_code=409, detail=f"missing chunks: {missing[:20]}")
    rec = _writable_record(db, user, s.record_id)
    a = RecordAttachment(
        id=s.attachment_id,
        record_id=rec.id,
        uploaded_by=user.id,
        kind=s.kind,
        mime_type=s.mime_type,
        size_bytes=s.size_bytes,
        name_ciphertext=s.name_ciphertext,
        name_nonce=s.name_nonce,
        name_wrapped_dek=s.name_wrapped_dek,
        content_ciphertext=b"",
        content_nonce=b"",
        content_wrapped_dek=s.content_wrapped_dek,
        key_version=s.key_version,
        content_format="stream-v1",
        chunk_size=s.chunk_size,
        chunk_count=s.chunk_count,
        stream_header=s.stream_header,
        storage_key=s.storage_key,
    )
    db.add(a)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="already finished") from None
    # The chunks now belong to the file, so they are not queued for removal.
    db.query(UploadSessionChunk).filter(UploadSessionChunk.session_id == s.id).delete()
    db.delete(s)
    db.commit()
    record_event(
        db, user.id, "attachment.upload",
        {"record_id": rec.id, "attachment_id": a.id, "kind": a.kind,
         "size_bytes": a.size_bytes, "format": "stream-v1", "chunks": a.chunk_count},
    )
    return _out(a)


@router.delete(
    "/attachments/uploads/{upload_id}",
    status_code=204,
    response_class=Response,
    dependencies=[Depends(_require_on)],
)
def cancel_upload(
    upload_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    s = db.get(UploadSession, upload_id)
    if s is None or s.user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    stream_files.drop_sessions(db, [s.id])
    db.commit()
    stream_files.remove_queued(db, limit=20)
    return Response(status_code=204)


@router.get("/attachments/{attachment_id}/chunks/{index}", response_class=Response)
def get_chunk(
    attachment_id: str,
    index: int,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """One encrypted chunk. Works even with the switch off, so stream files
    already stored keep opening (ADR-023 decision 4)."""
    a = db.get(RecordAttachment, attachment_id)
    if a is None or a.content_format != "stream-v1":
        raise HTTPException(status_code=404, detail="not found")
    if not _is_owner(db, user, a.record_id) and _shared_wraps(db, user, a.record_id).get(a.id) is None:
        raise HTTPException(status_code=404, detail="not found")
    if not 0 <= index < a.chunk_count:
        raise HTTPException(status_code=404, detail="not found")
    data = get_store().get(db, a.storage_key or "", index)
    if data is None:
        raise HTTPException(status_code=404, detail="not found")
    return Response(
        content=data,
        media_type="application/octet-stream",
        headers={"Cache-Control": "no-store"},
    )
