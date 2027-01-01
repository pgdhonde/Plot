"""Vendor document delivery into a user's Tijori inbox.

Flow (zero-knowledge end to end):

1. The user opts in by creating a Tijori ID and gives it to the vendor
   (e.g. a builder at flat handover) instead of an email address.
2. ADR-017: the partner asks to connect; the customer accepts, declines or
   blocks it in Partners. A blocked partner can't deliver. When
   ``partner_connection_required`` is on, only connected partners can.
3. The vendor, authenticated with its partner API key, fetches the user's
   account public key for that Tijori ID.
4. The vendor seals each field, and each file's name and content, on its
   side (X25519 + HKDF + AES-256-GCM, same envelope as the app; v2 binds
   each value to this delivery) and posts them. The server stores
   ciphertext only.
5. The user reviews the item in the inbox, then accepts it into a family
   (it becomes a normal record, re-sealed on the device) or rejects it.
   Either way the inbox copy of the ciphertext is erased. Items left
   undecided are erased after 30 days (services/partner_inbox.py).

Every step is written to the hash-chained audit log, without content.
"""
from __future__ import annotations

import base64
import binascii
from datetime import timedelta

from fastapi import APIRouter, Depends, Header, HTTPException, Request, Response, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.api.attachments import PARTNER_MIME_TYPES
from app.api.stream_files import CHUNK_SIZE as STREAM_CHUNK_SIZE
from app.api.stream_files import _chunk_body as read_chunk_body
from app.api.stream_files import chunk_count as stream_chunk_count
from app.api.stream_files import cipher_length as stream_cipher_length
from app.api.stream_files import parse_header
from app.api.deps import get_current_user
from app.api.records import _owner_key, _serialize, insert_encrypted_fields
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import (
    DeliveryAttachment,
    DeliveryFileChunk,
    Partner,
    PartnerConnection,
    PartnerDelivery,
    PartnerReport,
    Record,
    TijoriHandle,
    User,
    UserKey,
)
from app.schemas import (
    ATTACHMENT_KINDS,
    DeliveryFileContentOut,
    DeliveryFileIn,
    DeliveryFileOut,
    DeliveryStreamFileIn,
    DeliveryStreamFileOut,
    DeliveryIn,
    DeliveryReceipt,
    InboxAcceptIn,
    InboxItemOut,
    PartnerConnectIn,
    PartnerConnectionDecisionIn,
    PartnerConnectionOut,
    PartnerConnectOut,
    PartnerReportIn,
    RecipientKeyOut,
    RecordOut,
    Sealed,
    SealedField,
    SealedPerson,
    DeliveryHistoryOut,
    TijoriIdOut,
    TijoriIdPauseIn,
)
from app.services import category_codes, consent_ledger, delivery_files, partner_firms, support
from app.services import partner_shares as shares
from app.services import stream_files
from app.services.audit import record_event
from app.services.authz import require_membership
from app.services.file_store import get_store, new_storage_key
from app.services.keys import trusted_key
from app.services.partner_inbox import WAITING, aware, erase, expire_due
from app.services.partner_inbox import now as _now
from app.services.partners import (
    authenticate_partner,
    current_tijori_id,
    ensure_tijori_id,
    format_tijori_id,
    normalize_tijori_id,
)
from app.services.push import notify_user
from app.services.review_accounts import refuse_if_review_account

router = APIRouter()
settings = get_settings()

# AES-GCM adds a 16-byte tag to the plaintext.
_GCM_TAG = 16
# A partner whose request was declined or who was disconnected may ask again
# only after this long.
_ASK_AGAIN_AFTER = timedelta(days=7)


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def _decode(value: str, what: str) -> bytes:
    try:
        return base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail=f"{what} must be base64") from None


# =============================================================================
# Partner-facing
# =============================================================================


def _partner_for_call(
    request: Request,
    key: str | None,
    firm_headers: tuple[str | None, str | None, str | None],
    db: Session,
    *,
    chunks: bool,
) -> Partner:
    """The partner (or, for a portal, the firm) acting on this call. Chunk
    calls (ADR-023 Addendum A4) are counted in their own, larger buckets so
    that one 200 MB file doesn't use up the firm's 60 calls a minute; key
    checks and the failed-key limit are the same for both."""
    client_ip = request.client.host if request.client else "unknown"
    # Throttle by IP before touching the DB. A portal carries many firms, so
    # the ceiling is the portal's allowance; failed keys from one IP keep the
    # old, lower limit, so key guessing stays expensive.
    if chunks:
        limiter.hit(f"partner-chunk-ip:{client_ip}", settings.partner_chunks_per_minute * 2)
    else:
        limiter.hit(f"partner-ip:{client_ip}", max(
            settings.partner_rate_limit_per_minute * 2,
            settings.partner_portal_rate_limit_per_minute,
        ))
    partner, prefix = authenticate_partner(db, key)
    if partner is None:
        record_event(db, None, "partner.auth_failed", {"key_prefix": prefix, "ip": client_ip})
        limiter.hit(f"partner-ip-failed:{client_ip}", settings.partner_rate_limit_per_minute * 2)
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="invalid partner key")
    bucket, per_minute = (("partner-chunk", settings.partner_chunks_per_minute) if chunks
                          else ("partner", settings.partner_rate_limit_per_minute))
    if not partner_firms.is_portal(partner):
        if any(h is not None for h in firm_headers):
            raise HTTPException(status_code=400, detail="firm headers are only for portals")
        limiter.hit(f"{bucket}:{partner.id}", per_minute)
        return partner
    if not partner_firms.firms_on():
        raise HTTPException(status_code=400, detail="firms behind a portal are not switched on")
    if not chunks:
        limiter.hit(f"portal:{partner.id}", settings.partner_portal_rate_limit_per_minute)
    firm = partner_firms.resolve_firm(db, partner, *firm_headers)
    limiter.hit(f"{bucket}:{firm.id}", per_minute)
    return firm


def get_partner(
    request: Request,
    x_tijori_partner_key: str | None = Header(default=None),
    x_tijori_firm_id: str | None = Header(default=None),
    x_tijori_firm_name: str | None = Header(default=None),
    x_tijori_firm_type: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> Partner:
    """The partner acting on this call. For a portal (ADR-017 slice 4) it is
    the firm named in the firm headers, so everything after this is scoped
    to that firm."""
    return _partner_for_call(
        request, x_tijori_partner_key,
        (x_tijori_firm_id, x_tijori_firm_name, x_tijori_firm_type), db, chunks=False)


def get_partner_for_chunks(
    request: Request,
    x_tijori_partner_key: str | None = Header(default=None),
    x_tijori_firm_id: str | None = Header(default=None),
    x_tijori_firm_name: str | None = Header(default=None),
    x_tijori_firm_type: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> Partner:
    """As get_partner, for chunk downloads and uploads (ADR-023 A4)."""
    return _partner_for_call(
        request, x_tijori_partner_key,
        (x_tijori_firm_id, x_tijori_firm_name, x_tijori_firm_type), db, chunks=True)


def slice1_on() -> bool:
    """ADR-017 slice 1 switched on for this server (TIJORI_PARTNER_API)."""
    return (settings.partner_api or "").strip().lower() == "on"


def require_slice1() -> None:
    """Connections and files answer 404 while slice 1 is off, as if the
    endpoints didn't exist."""
    if not slice1_on():
        raise HTTPException(status_code=404, detail="Not Found")


def _active_handle(db: Session, tijori_id: str) -> TijoriHandle | None:
    return db.scalars(
        select(TijoriHandle).where(
            TijoriHandle.handle == normalize_tijori_id(tijori_id),
            TijoriHandle.active,
            # A paused ID answers like an unknown one (ADR-022).
            TijoriHandle.paused.is_(False),
        )
    ).first()


def _active_key(db: Session, user_id: str) -> UserKey | None:
    # Only the key fixed at crypto setup (ADR-005 F1).
    return trusted_key(db, user_id)


def _connection(db: Session, partner_id: str, user_id: str) -> PartnerConnection | None:
    return db.scalars(
        select(PartnerConnection).where(
            PartnerConnection.partner_id == partner_id,
            PartnerConnection.user_id == user_id,
        )
    ).first()


def _reachable_handle(db: Session, partner: Partner, tijori_id: str) -> TijoriHandle:
    """The customer behind [tijori_id], if this partner may deliver to them.
    A partner the customer blocked gets the same 404 as an unknown ID, so a
    block isn't revealed."""
    handle = _active_handle(db, tijori_id)
    conn = _connection(db, partner.id, handle.user_id) if handle else None
    if handle is None or (conn is not None and conn.status == "blocked"):
        raise HTTPException(status_code=404, detail="unknown tijori id")
    if settings.partner_connection_required and (conn is None or conn.status != "active"):
        raise HTTPException(status_code=403, detail="the customer has not accepted a connection")
    return handle


@router.get("/partner/recipients/{tijori_id}/key", response_model=RecipientKeyOut)
def partner_recipient_key(
    tijori_id: str,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> RecipientKeyOut:
    """Public key to seal a delivery to. Reveals nothing else about the user."""
    try:
        handle = _reachable_handle(db, partner, tijori_id)
    except HTTPException:
        record_event(db, None, "partner.recipient_lookup",
                     {"partner_id": partner.id, "found": False})
        raise
    key = _active_key(db, handle.user_id)
    record_event(
        db,
        None,
        "partner.recipient_lookup",
        {"partner_id": partner.id, "found": key is not None},
    )
    if key is None:
        raise HTTPException(status_code=404, detail="unknown tijori id")
    return RecipientKeyOut(
        tijori_id=format_tijori_id(handle.handle),
        public_key=base64.b64encode(key.public_key).decode(),
        key_version=key.version,
    )


@router.post(
    "/partner/connections", response_model=PartnerConnectOut,
    dependencies=[Depends(require_slice1)],
)
def partner_connect(
    body: PartnerConnectIn,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> PartnerConnectOut:
    """Ask the customer behind a Tijori ID to connect (ADR-017). Returns the
    connection's status: pending, active, or declined/disconnected when it's
    too soon to ask again."""
    handle = _active_handle(db, body.tijori_id)
    conn = _connection(db, partner.id, handle.user_id) if handle else None
    if handle is None or (conn is not None and conn.status == "blocked"):
        raise HTTPException(status_code=404, detail="unknown tijori id")
    now = _now()
    if conn is not None and conn.status in {"pending", "active"}:
        return PartnerConnectOut(status=conn.status)
    if conn is not None and conn.decided_at and now - aware(conn.decided_at) < _ASK_AGAIN_AFTER:
        return PartnerConnectOut(status=conn.status)
    if conn is None:
        conn = PartnerConnection(partner_id=partner.id, user_id=handle.user_id)
        db.add(conn)
    conn.status = "pending"
    conn.requested_at = now
    conn.decided_at = None
    db.commit()
    record_event(
        db, None, "partner.connection_requested",
        {"partner_id": partner.id, "connection_id": conn.id, "recipient_user_id": handle.user_id},
    )
    notify_user(db, handle.user_id, "partner_connection")
    return PartnerConnectOut(status="pending")


def _check_base64(field: SealedField) -> None:
    try:
        for value in (field.ciphertext, field.nonce, field.wrapped_dek):
            base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(
            status_code=422, detail="fields must be base64 encoded"
        ) from None


def _files_received(db: Session, delivery_id: str) -> int:
    """Files fully arrived; a chunked one counts once every chunk has."""
    return delivery_files.files_received(db, delivery_id)


def _receipt(db: Session, d: PartnerDelivery) -> DeliveryReceipt:
    return DeliveryReceipt(
        id=d.id,
        status=d.status,
        files_expected=d.files_expected or 0,
        files_received=_files_received(db, d.id),
    )


@router.get("/partner/categories")
def partner_categories(partner: Partner = Depends(get_partner)) -> list[dict]:
    """The category and sub-type codes this partner may send (ADR-021)."""
    return category_codes.catalogue(list(partner.allowed_categories or []))


@router.post("/partner/deliveries", response_model=DeliveryReceipt, status_code=201)
def partner_deliver(
    body: DeliveryIn,
    request: Request,
    idempotency_key: str = Header(min_length=8, max_length=128),
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> DeliveryReceipt:
    content_length = int(request.headers.get("content-length") or 0)
    if content_length > settings.partner_max_payload_bytes:
        raise HTTPException(status_code=413, detail="payload too large")
    if len(body.fields) > settings.partner_max_fields:
        raise HTTPException(status_code=422, detail="too many fields")
    if not body.fields and body.files_expected == 0:
        raise HTTPException(status_code=422, detail="send at least one field or file")
    if not slice1_on():
        if body.files_expected:
            raise HTTPException(status_code=422, detail="files are not accepted yet")
        if body.sent_by or body.for_person:
            raise HTTPException(
                status_code=422, detail="sent_by and for_person are not accepted yet"
            )
    if body.for_person is not None:
        _check_base64(SealedField(field_key="__for_person", **body.for_person.model_dump()))
    if body.files_expected > settings.delivery_max_files:
        raise HTTPException(status_code=422, detail="too many files")
    try:
        category, subtype = category_codes.resolve(body.category_code, body.subtype_code)
    except category_codes.CodeError as e:
        raise HTTPException(status_code=422, detail=str(e)) from None
    if category not in (partner.allowed_categories or []):
        record_event(
            db,
            None,
            "partner.category_denied",
            {"partner_id": partner.id, "category": category,
             "category_code": body.category_code},
        )
        raise HTTPException(status_code=403, detail="category not allowed for this partner")
    for field in body.fields:
        _check_base64(field)
    # Envelope v2 binds each value to its delivery, so the partner must
    # choose the delivery's id up front.
    if body.id is None and (
        body.files_expected or body.for_person or any(f.key_version >= 2 for f in body.fields)
    ):
        raise HTTPException(status_code=422, detail="id is required for files and v2 fields")

    # Retries with the same key return the original delivery, not a duplicate.
    existing = db.scalars(
        select(PartnerDelivery).where(
            PartnerDelivery.partner_id == partner.id,
            PartnerDelivery.idempotency_key == idempotency_key,
        )
    ).first()
    if existing is not None:
        return _receipt(db, existing)
    if body.id is not None and db.get(PartnerDelivery, body.id) is not None:
        raise HTTPException(status_code=409, detail="a delivery with this id already exists")

    handle = _reachable_handle(db, partner, body.tijori_id)

    delivery = PartnerDelivery(
        partner_id=partner.id,
        recipient_user_id=handle.user_id,
        idempotency_key=idempotency_key,
        category=category,
        subtype_meta=subtype,
        title_meta=body.title_meta,
        fields=[f.model_dump() for f in body.fields],
        files_expected=body.files_expected,
        sent_by=body.sent_by.strip(),
        for_person=body.for_person.model_dump() if body.for_person else None,
        # Hidden from the customer until every file has arrived.
        status="uploading" if body.files_expected else "pending",
        expires_at=_now() + timedelta(days=settings.delivery_ttl_days),
    )
    if body.id is not None:
        delivery.id = body.id
    db.add(delivery)
    db.commit()
    record_event(
        db,
        None,
        "partner.delivery_created",
        {
            "partner_id": partner.id,
            "delivery_id": delivery.id,
            "recipient_user_id": handle.user_id,
            "category": category,
            "subtype_code": body.subtype_code,
            "field_count": len(body.fields),
            "files_expected": body.files_expected,
        },
    )
    if delivery.status == "pending":
        notify_user(db, handle.user_id, "delivery")
    return _receipt(db, delivery)


def _partner_delivery(db: Session, partner: Partner, delivery_id: str) -> PartnerDelivery:
    d = db.get(PartnerDelivery, delivery_id)
    # Another partner's delivery looks like a missing one.
    if d is None or d.partner_id != partner.id:
        raise HTTPException(status_code=404, detail="not found")
    return d


@router.post(
    "/partner/deliveries/{delivery_id}/files", response_model=DeliveryReceipt, status_code=201,
    dependencies=[Depends(require_slice1)],
)
def partner_deliver_file(
    delivery_id: str,
    body: DeliveryFileIn,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> DeliveryReceipt:
    """Add one sealed file to a delivery. When the last expected file
    arrives the delivery appears in the customer's inbox."""
    d = _partner_delivery(db, partner, delivery_id)
    if body.id is not None:
        same = db.get(DeliveryAttachment, body.id)
        if same is not None:
            if same.delivery_id != d.id or same.content_format != delivery_files.WHOLE_V1:
                raise HTTPException(status_code=409, detail="a file with this id already exists")
            return _receipt(db, d)  # a retry of a file that already arrived
    delivery_files.drop_stale(db, delivery_id=d.id)
    _check_open_for_file(db, d, body.kind, body.mime_type)

    content = _decode(body.content.ciphertext, "content")
    if len(content) > settings.attachment_max_bytes + _GCM_TAG:
        raise HTTPException(status_code=413, detail="file too large")
    if len(content) != body.size_bytes + _GCM_TAG:
        raise HTTPException(status_code=422, detail="size does not match content")
    name = _decode(body.name.ciphertext, "name")
    if len(name) > 1024:
        raise HTTPException(status_code=422, detail="file name too long")
    # ADR-023 Addendum B4: whole files count too.
    delivery_files.check_inbox(db, d.recipient_user_id, body.size_bytes)
    delivery_files.take_daily(db, partner.id, body.size_bytes)

    item = DeliveryAttachment(
        delivery_id=d.id,
        kind=body.kind,
        mime_type=body.mime_type,
        size_bytes=body.size_bytes,
        name_ciphertext=name,
        name_nonce=_decode(body.name.nonce, "nonce"),
        name_wrapped_dek=_decode(body.name.wrapped_dek, "wrapped_dek"),
        content_ciphertext=content,
        content_nonce=_decode(body.content.nonce, "nonce"),
        content_wrapped_dek=_decode(body.content.wrapped_dek, "wrapped_dek"),
    )
    if body.id is not None:
        item.id = body.id
    db.add(item)
    db.flush()
    complete = _files_received(db, d.id) >= (d.files_expected or 0)
    if complete:
        d.status = "pending"
    db.commit()
    record_event(
        db, None, "partner.delivery_file_added",
        {"partner_id": partner.id, "delivery_id": d.id, "file_id": item.id,
         "size_bytes": body.size_bytes, "complete": complete},
    )
    if complete:
        notify_user(db, d.recipient_user_id, "delivery")
    return _receipt(db, d)


def _check_open_for_file(db: Session, d: PartnerDelivery, kind: str, mime_type: str) -> None:
    """A new file may join this delivery: still uploading, not expired, a
    file still expected (counting ones still arriving in chunks) and an
    allowed type."""
    if d.status != "uploading":
        raise HTTPException(status_code=409, detail=f"delivery is {d.status}")
    if aware(d.expires_at) < _now():
        raise HTTPException(status_code=410, detail="delivery expired")
    if delivery_files.files_started(db, d.id) >= (d.files_expected or 0):
        raise HTTPException(status_code=409, detail="all files already received")
    if kind not in ATTACHMENT_KINDS:
        raise HTTPException(status_code=422, detail="unknown attachment kind")
    if mime_type not in PARTNER_MIME_TYPES:
        raise HTTPException(status_code=415, detail="only images, PDFs and voice notes")


# --- Files in chunks (ADR-023 Addendum B) ------------------------------------
#
#   POST   /partner/deliveries/{d}/files/uploads                  start (or resume)
#   GET    /partner/deliveries/{d}/files/uploads/{file}           chunks received
#   PUT    /partner/deliveries/{d}/files/uploads/{file}/chunks/{n} raw bytes
#   POST   /partner/deliveries/{d}/files/uploads/{file}/complete  the file counts
#   DELETE /partner/deliveries/{d}/files/uploads/{file}           cancel
#
# The firm seals each 1 MiB chunk with Tijori stream v1 under
# dlv:<delivery>|file:<file>|content and wraps the file key to the customer;
# the server stores only the sealed chunks. The delivery reaches the inbox
# only when every file is complete. Unfinished uploads are dropped after
# stream_upload_hours (24).


def _require_stream_deliveries() -> None:
    if not delivery_files.enabled():
        raise HTTPException(status_code=404, detail="Not Found")


def _upload_expires_at(a: DeliveryAttachment):
    return aware(a.created_at) + timedelta(hours=settings.stream_upload_hours)


def _chunks_received(db: Session, a: DeliveryAttachment) -> list[int]:
    return sorted(db.scalars(
        select(DeliveryFileChunk.chunk_index).where(DeliveryFileChunk.file_id == a.id)
    ))


def _stream_out(db: Session, a: DeliveryAttachment) -> DeliveryStreamFileOut:
    return DeliveryStreamFileOut(
        file_id=a.id,
        chunk_size=a.chunk_size,
        chunk_count=a.chunk_count,
        received=list(range(a.chunk_count)) if a.complete else _chunks_received(db, a),
        complete=bool(a.complete),
        expires_at=_upload_expires_at(a).isoformat(),
    )


def _partner_stream_file(
    db: Session, partner: Partner, delivery_id: str, file_id: str
) -> tuple[PartnerDelivery, DeliveryAttachment]:
    """This firm's chunked file in this delivery; anything else looks
    missing. An unfinished one past its 24 hours answers 410."""
    d = _partner_delivery(db, partner, delivery_id)
    a = db.get(DeliveryAttachment, file_id)
    if a is None or a.delivery_id != d.id or a.content_format != delivery_files.STREAM_V1:
        raise HTTPException(status_code=404, detail="not found")
    if not a.complete and _upload_expires_at(a) <= _now():
        raise HTTPException(status_code=410, detail="upload expired")
    return d, a


@router.post(
    "/partner/deliveries/{delivery_id}/files/uploads",
    response_model=DeliveryStreamFileOut, status_code=201,
    dependencies=[Depends(require_slice1), Depends(_require_stream_deliveries)],
)
def partner_start_stream_file(
    delivery_id: str,
    body: DeliveryStreamFileIn,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> DeliveryStreamFileOut:
    """Start sending one file in chunks. Starting again with the same file
    id, size and header returns the same upload, so a lost answer is safe."""
    d = _partner_delivery(db, partner, delivery_id)
    header = parse_header(body.stream_header)
    same = db.get(DeliveryAttachment, body.id)
    if same is not None:
        if (same.delivery_id != d.id or same.content_format != delivery_files.STREAM_V1
                or same.size_bytes != body.size_bytes or same.stream_header != header):
            raise HTTPException(status_code=409, detail="a file with this id already exists")
        return _stream_out(db, _partner_stream_file(db, partner, d.id, same.id)[1])
    if delivery_files.STREAM_V1 not in shares.file_formats(db, partner):
        raise HTTPException(
            status_code=409, detail="declare stream-v1 in /partner/capabilities first")
    if body.chunk_size != STREAM_CHUNK_SIZE:
        raise HTTPException(status_code=422, detail="unsupported chunk size")
    if body.size_bytes > stream_files.max_file_bytes():
        raise HTTPException(status_code=413, detail="file too large")
    delivery_files.drop_stale(db, delivery_id=d.id)
    _check_open_for_file(db, d, body.kind, body.mime_type)
    name = _decode(body.name.ciphertext, "name")
    if len(name) > 1024:
        raise HTTPException(status_code=422, detail="file name too long")
    wrapped = _decode(body.content_wrapped_dek, "content_wrapped_dek")
    delivery_files.check_inbox(db, d.recipient_user_id, body.size_bytes)
    delivery_files.take_daily(db, partner.id, body.size_bytes)
    a = DeliveryAttachment(
        id=body.id,
        delivery_id=d.id,
        kind=body.kind,
        mime_type=body.mime_type,
        size_bytes=body.size_bytes,
        name_ciphertext=name,
        name_nonce=_decode(body.name.nonce, "nonce"),
        name_wrapped_dek=_decode(body.name.wrapped_dek, "wrapped_dek"),
        content_ciphertext=b"",
        content_nonce=b"",
        content_wrapped_dek=wrapped,
        content_format=delivery_files.STREAM_V1,
        chunk_size=STREAM_CHUNK_SIZE,
        chunk_count=stream_chunk_count(body.size_bytes),
        stream_header=header,
        storage_key=new_storage_key(),
        complete=False,
    )
    db.add(a)
    try:
        db.commit()
    except IntegrityError:
        # The same start arrived twice at once.
        db.rollback()
        raise HTTPException(status_code=409, detail="a file with this id already exists") from None
    record_event(
        db, None, "delivery.file_upload_started",
        {"partner_id": partner.id, "delivery_id": d.id, "file_id": a.id,
         "size_bytes": a.size_bytes, "chunks": a.chunk_count},
    )
    return _stream_out(db, a)


@router.get(
    "/partner/deliveries/{delivery_id}/files/uploads/{file_id}",
    response_model=DeliveryStreamFileOut,
    dependencies=[Depends(require_slice1), Depends(_require_stream_deliveries)],
)
def partner_stream_file_status(
    delivery_id: str,
    file_id: str,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> DeliveryStreamFileOut:
    """Which chunks have arrived, to resume after a break."""
    return _stream_out(db, _partner_stream_file(db, partner, delivery_id, file_id)[1])


@router.put(
    "/partner/deliveries/{delivery_id}/files/uploads/{file_id}/chunks/{index}",
    status_code=204, response_class=Response,
    dependencies=[Depends(require_slice1), Depends(_require_stream_deliveries)],
)
def partner_put_delivery_chunk(
    delivery_id: str,
    file_id: str,
    index: int,
    data: bytes = Depends(read_chunk_body),
    partner: Partner = Depends(get_partner_for_chunks),
    db: Session = Depends(get_db),
) -> Response:
    """One sealed chunk as raw bytes, exactly the right length. Sending the
    same chunk again is safe."""
    d, a = _partner_stream_file(db, partner, delivery_id, file_id)
    if d.status != "uploading" or a.complete:
        raise HTTPException(status_code=409, detail="this file is not being sent")
    if not 0 <= index < a.chunk_count:
        raise HTTPException(status_code=422, detail="no such chunk")
    if len(data) != stream_cipher_length(a.size_bytes, index):
        raise HTTPException(status_code=422, detail="wrong chunk length")
    get_store().put(db, a.storage_key or "", index, data)
    if db.get(DeliveryFileChunk, (a.id, index)) is None:
        db.add(DeliveryFileChunk(file_id=a.id, chunk_index=index))
    try:
        db.commit()
    except IntegrityError:
        # The same chunk arrived twice at once: one of them is enough.
        db.rollback()
    return Response(status_code=204)


@router.post(
    "/partner/deliveries/{delivery_id}/files/uploads/{file_id}/complete",
    response_model=DeliveryReceipt,
    dependencies=[Depends(require_slice1), Depends(_require_stream_deliveries)],
)
def partner_complete_stream_file(
    delivery_id: str,
    file_id: str,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> DeliveryReceipt:
    """Every chunk is there: the file counts. When it is the last expected
    file the delivery appears in the customer's inbox."""
    d, a = _partner_stream_file(db, partner, delivery_id, file_id)
    if a.complete:
        return _receipt(db, d)  # a retry
    if d.status != "uploading":
        raise HTTPException(status_code=409, detail=f"delivery is {d.status}")
    missing = sorted(set(range(a.chunk_count)) - set(_chunks_received(db, a)))
    if missing:
        raise HTTPException(status_code=409, detail=f"missing chunks: {missing[:20]}")
    a.complete = True
    db.query(DeliveryFileChunk).filter(DeliveryFileChunk.file_id == a.id).delete()
    db.flush()
    done = _files_received(db, d.id) >= (d.files_expected or 0)
    if done:
        d.status = "pending"
    db.commit()
    record_event(
        db, None, "delivery.file_upload_completed",
        {"partner_id": partner.id, "delivery_id": d.id, "file_id": a.id,
         "size_bytes": a.size_bytes, "chunks": a.chunk_count, "complete": done},
    )
    if done:
        notify_user(db, d.recipient_user_id, "delivery")
    return _receipt(db, d)


@router.delete(
    "/partner/deliveries/{delivery_id}/files/uploads/{file_id}",
    status_code=204, response_class=Response,
    dependencies=[Depends(require_slice1), Depends(_require_stream_deliveries)],
)
def partner_cancel_stream_file(
    delivery_id: str,
    file_id: str,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> Response:
    """Cancel an unfinished upload: its chunks are removed and its bytes
    go back to today's allowance. A finished file can't be taken back."""
    d = _partner_delivery(db, partner, delivery_id)
    a = db.get(DeliveryAttachment, file_id)
    if a is None or a.delivery_id != d.id or a.content_format != delivery_files.STREAM_V1:
        raise HTTPException(status_code=404, detail="not found")
    if a.complete:
        raise HTTPException(status_code=409, detail="this file has already arrived")
    delivery_files.drop_file(db, a, partner.id)
    db.commit()
    record_event(db, None, "delivery.file_upload_cancelled",
                 {"partner_id": partner.id, "delivery_id": d.id, "file_id": file_id})
    stream_files.remove_queued(db, limit=20)
    return Response(status_code=204)


@router.get("/partner/deliveries/{delivery_id}", response_model=DeliveryReceipt)
def partner_delivery_status(
    delivery_id: str,
    partner: Partner = Depends(get_partner),
    db: Session = Depends(get_db),
) -> DeliveryReceipt:
    """uploading, pending, accepted, rejected, withdrawn or expired."""
    d = _partner_delivery(db, partner, delivery_id)
    if d.status in WAITING and aware(d.expires_at) < _now():
        expire_due(db, user_id=d.recipient_user_id)
        db.refresh(d)
    return _receipt(db, d)


# =============================================================================
# User-facing: Tijori ID
# =============================================================================


def _id_out(handle: TijoriHandle | None) -> TijoriIdOut:
    if handle is None:
        return TijoriIdOut(tijori_id=None, paused=False)
    return TijoriIdOut(tijori_id=format_tijori_id(handle.handle), paused=bool(handle.paused))


def _ensure_id(db: Session, user: User) -> TijoriHandle | None:
    """The user's permanent Tijori ID, created now if they have encryption
    set up but no ID yet (ADR-022). None before encryption is set up."""
    if _active_key(db, user.id) is None:
        return current_tijori_id(db, user.id)
    handle, created = ensure_tijori_id(db, user.id)
    if created:
        db.commit()
        record_event(db, user.id, "tijori_id.created", {"paused": bool(handle.paused)})
    return handle


@router.get("/me/tijori-id", response_model=TijoriIdOut)
def get_tijori_id(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> TijoriIdOut:
    return _id_out(_ensure_id(db, user))


@router.post("/me/tijori-id", response_model=TijoriIdOut)
def create_tijori_id(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> TijoriIdOut:
    """Return the Tijori ID, creating it if missing. Never replaces it
    (ADR-022): older app builds that ask to replace get the same ID back."""
    if _active_key(db, user.id) is None:
        raise HTTPException(status_code=409, detail="set up encryption keys first")
    return _id_out(_ensure_id(db, user))


def _set_paused(db: Session, user: User, paused: bool) -> TijoriIdOut:
    handle = _ensure_id(db, user)
    if handle is None:
        raise HTTPException(status_code=409, detail="set up encryption keys first")
    if bool(handle.paused) != paused:
        handle.paused = paused
        db.commit()
        record_event(
            db, user.id, "tijori_id.paused" if paused else "tijori_id.resumed", {}
        )
    return _id_out(handle)


@router.put("/me/tijori-id/pause", response_model=TijoriIdOut)
def pause_tijori_id(
    body: TijoriIdPauseIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TijoriIdOut:
    """Pause or resume partner requests. The ID stays the same (ADR-022)."""
    return _set_paused(db, user, body.paused)


@router.delete("/me/tijori-id", response_model=TijoriIdOut)
def turn_off_tijori_id(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> TijoriIdOut:
    """Older app builds' "turn off": now pauses instead (ADR-022)."""
    return _set_paused(db, user, True)


# =============================================================================
# User-facing: partner connections (ADR-017)
# =============================================================================


def _connection_out(db: Session, c: PartnerConnection) -> PartnerConnectionOut:
    partner = db.get(Partner, c.partner_id)
    return PartnerConnectionOut(
        id=c.id,
        partner_id=c.partner_id,
        partner_name=partner.name if partner else "Unknown partner",
        partner_kind=partner.kind if partner else "",
        categories=list(partner.allowed_categories or []) if partner else [],
        status=c.status,
        requested_at=aware(c.requested_at).isoformat(),
        decided_at=aware(c.decided_at).isoformat() if c.decided_at else None,
        contacts=partner_contacts(partner) if partner else {},
        via=_portal_name(db, partner),
        previous_name=partner.previous_name if partner else "",
        renamed_at=aware(partner.renamed_at).isoformat()
        if partner and partner.renamed_at else None,
    )


def _portal_name(db: Session, partner: Partner | None) -> str:
    if partner is None or partner.parent_id is None:
        return ""
    portal = db.get(Partner, partner.parent_id)
    return portal.name if portal else ""


def partner_contacts(partner: Partner) -> dict[str, str]:
    """The firm's directory entry, without empty values."""
    values = {
        "phone": partner.contact_phone,
        "email": partner.contact_email,
        "website": partner.website,
        "address": partner.address,
        "privacy_contact": partner.privacy_contact,
        "grievance_contact": partner.grievance_contact,
    }
    return {k: v for k, v in values.items() if v}


@router.get(
    "/partners/connections", response_model=list[PartnerConnectionOut],
    dependencies=[Depends(require_slice1)],
)
def list_connections(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[PartnerConnectionOut]:
    rows = db.scalars(
        select(PartnerConnection)
        .where(PartnerConnection.user_id == user.id)
        .order_by(PartnerConnection.requested_at.desc())
    ).all()
    return [_connection_out(db, c) for c in rows]


# action -> (statuses it can start from, new status, consent action)
_DECISIONS = {
    "accept": ({"pending"}, "active", "granted"),
    "decline": ({"pending"}, "declined", "refused"),
    "disconnect": ({"active"}, "disconnected", "withdrawn"),
    "block": ({"pending", "active", "declined", "disconnected"}, "blocked", None),
}


@router.post(
    "/partners/connections/{connection_id}/{action}", response_model=PartnerConnectionOut,
    dependencies=[Depends(require_slice1)],
)
def decide_connection(
    connection_id: str,
    action: str,
    body: PartnerConnectionDecisionIn,
    request: Request,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> PartnerConnectionOut:
    refuse_if_review_account(user)  # ADR-024
    if action not in _DECISIONS:
        raise HTTPException(status_code=404, detail="not found")
    c = db.get(PartnerConnection, connection_id)
    # 404 for other users' connections: don't confirm they exist.
    if c is None or c.user_id != user.id:
        raise HTTPException(status_code=404, detail="not found")
    erased = _decide(db, user, c, action, body.notice_version, body.notice_hash, request)
    db.commit()
    record_event(
        db, user.id, f"partner.connection_{c.status}",
        {"connection_id": c.id, "partner_id": c.partner_id, "erased_deliveries": erased},
    )
    return _connection_out(db, c)


def _decide(
    db: Session,
    user: User,
    c: PartnerConnection,
    action: str,
    notice_version: str,
    notice_hash: str | None,
    request: Request,
) -> int:
    """Apply [action] to the connection with its consent row; returns how
    many waiting deliveries were erased. Does not commit: the caller commits
    the change and its consent row together."""
    allowed_from, new_status, consent_action = _DECISIONS[action]
    if c.status not in allowed_from:
        raise HTTPException(status_code=409, detail=f"connection is {c.status}")
    if consent_action is None:  # block: refusing a request, or ending a connection
        consent_action = "withdrawn" if c.status == "active" else "refused"
    partner = db.get(Partner, c.partner_id)

    # The connection change and its consent row are saved together.
    consent_ledger.partner_connection_event(
        db,
        user_id=user.id,
        email=user.email,
        connection_id=c.id,
        categories=list(partner.allowed_categories or []) if partner else [],
        action=consent_action,
        affirmative_action="tapped_button",
        notice_version=notice_version,
        notice_hash=notice_hash,
        request=request,
    )
    c.status = new_status
    c.decided_at = _now()
    # Ending or blocking a connection erases what that partner left waiting.
    erased = 0
    if new_status in {"disconnected", "blocked"}:
        for d in db.scalars(
            select(PartnerDelivery).where(
                PartnerDelivery.partner_id == c.partner_id,
                PartnerDelivery.recipient_user_id == user.id,
                PartnerDelivery.status.in_(WAITING),
            )
        ).all():
            erase(db, d, "withdrawn")
            erased += 1
        # ADR-017 slice 3: shares with that firm end and its open requests
        # are withdrawn.
        from app.services import partner_shares  # noqa: PLC0415

        partner_shares.end_for_connection(db, c.partner_id, user.id)
    return erased


def _partner_known_to(db: Session, user: User, partner_id: str) -> bool:
    """The customer has dealt with this firm: a connection or a delivery.
    Other firms look missing (no probing which partners exist)."""
    if _connection(db, partner_id, user.id) is not None:
        return True
    return db.scalars(
        select(PartnerDelivery.id).where(
            PartnerDelivery.partner_id == partner_id,
            PartnerDelivery.recipient_user_id == user.id,
            PartnerDelivery.status != "uploading",
        )
    ).first() is not None


@router.post(
    "/partners/{partner_id}/report", status_code=201,
    dependencies=[Depends(require_slice1)],
)
def report_partner(
    partner_id: str,
    body: PartnerReportIn,
    request: Request,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Report a firm to Tijori (ADR-017 slice 2), and block it if asked."""
    partner = db.get(Partner, partner_id)
    if partner is None or not _partner_known_to(db, user, partner_id):
        raise HTTPException(status_code=404, detail="not found")
    limiter.hit(f"partner-report:{user.id}", 10)
    report = PartnerReport(
        partner_id=partner_id, user_id=user.id, reason=body.reason, note=body.note.strip()
    )
    db.add(report)
    blocked = False
    if body.block:
        if not body.notice_version:
            raise HTTPException(status_code=422, detail="notice_version is required to block")
        c = _connection(db, partner_id, user.id)
        if c is None:
            # Never asked to connect (it only sent documents): blocking
            # records a refusal.
            c = PartnerConnection(partner_id=partner_id, user_id=user.id, status="pending")
            db.add(c)
            db.flush()
        if c.status != "blocked":
            _decide(db, user, c, "block", body.notice_version, body.notice_hash, request)
        blocked = True
    db.commit()
    record_event(
        db, user.id, "partner.reported",
        {"partner_id": partner_id, "report_id": report.id, "reason": body.reason,
         "blocked": blocked},
    )
    support.alert_grievance_officer("Firm report", report.id[:8], f"reason: {body.reason}")
    return {"id": report.id, "blocked": blocked}


# =============================================================================
# User-facing: inbox
# =============================================================================


def _delivery_stream_fields(a: DeliveryAttachment) -> dict:
    """How to read a chunked delivery file (ADR-023 Addendum B); nothing
    extra for a whole one."""
    if a.content_format != delivery_files.STREAM_V1:
        return {}
    return dict(
        content_format=delivery_files.STREAM_V1,
        chunk_size=a.chunk_size,
        chunk_count=a.chunk_count,
        stream_header=_b64(a.stream_header or b""),
        content_wrapped_dek=_b64(a.content_wrapped_dek),
    )


def _file_out(a: DeliveryAttachment) -> DeliveryFileOut:
    return DeliveryFileOut(
        id=a.id,
        kind=a.kind,
        mime_type=a.mime_type,
        size_bytes=a.size_bytes,
        name=Sealed(
            ciphertext=_b64(a.name_ciphertext),
            nonce=_b64(a.name_nonce),
            wrapped_dek=_b64(a.name_wrapped_dek),
        ),
        **_delivery_stream_fields(a),
    )


def _inbox_item(db: Session, d: PartnerDelivery) -> InboxItemOut:
    partner = db.get(Partner, d.partner_id)
    conn = _connection(db, d.partner_id, d.recipient_user_id)
    files = db.scalars(
        select(DeliveryAttachment)
        .where(DeliveryAttachment.delivery_id == d.id,
               DeliveryAttachment.complete.is_(True))
        .order_by(DeliveryAttachment.created_at)
    ).all()
    return InboxItemOut(
        id=d.id,
        partner_name=partner.name if partner else "Unknown sender",
        partner_kind=partner.kind if partner else "",
        category=d.category,
        subtype_meta=d.subtype_meta,
        title_meta=d.title_meta,
        status=d.status,
        created_at=aware(d.created_at).isoformat(),
        expires_at=aware(d.expires_at).isoformat(),
        fields=[SealedField(**f) for f in (d.fields or [])],
        partner_id=d.partner_id,
        partner_categories=list(partner.allowed_categories or []) if partner else [],
        connected=conn is not None and conn.status == "active",
        files=[_file_out(a) for a in files],
        sent_by=d.sent_by or "",
        for_person=SealedPerson(**d.for_person) if d.for_person else None,
    )


def _pending_delivery(db: Session, user: User, delivery_id: str) -> PartnerDelivery:
    d = db.get(PartnerDelivery, delivery_id)
    # 404 for other users' items: don't confirm they exist.
    if d is None or d.recipient_user_id != user.id or d.status == "uploading":
        raise HTTPException(status_code=404, detail="not found")
    if d.status != "pending":
        raise HTTPException(status_code=409, detail=f"already {d.status}")
    if aware(d.expires_at) < _now():
        raise HTTPException(status_code=410, detail="delivery expired")
    return d


@router.get("/inbox", response_model=list[InboxItemOut])
def list_inbox(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[InboxItemOut]:
    # Nothing past its 30 days is ever shown, even if the daily run is late.
    expire_due(db, user_id=user.id)
    items = db.scalars(
        select(PartnerDelivery)
        .where(
            PartnerDelivery.recipient_user_id == user.id,
            PartnerDelivery.status == "pending",
        )
        .order_by(PartnerDelivery.created_at.desc())
    ).all()
    return [_inbox_item(db, d) for d in items]


_DECIDED = ("accepted", "rejected", "expired", "withdrawn")


@router.get(
    "/inbox/history", response_model=list[DeliveryHistoryOut],
    dependencies=[Depends(require_slice1)],
)
def inbox_history(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[DeliveryHistoryOut]:
    """Decided deliveries from the last 12 months (ADR-017 slice 2).
    Metadata only: their content was erased when they were decided."""
    expire_due(db, user_id=user.id)
    since = _now() - timedelta(days=settings.delivery_history_days)
    rows = db.scalars(
        select(PartnerDelivery)
        .where(
            PartnerDelivery.recipient_user_id == user.id,
            PartnerDelivery.status.in_(_DECIDED),
            PartnerDelivery.created_at >= since,
        )
        .order_by(PartnerDelivery.created_at.desc())
        .limit(500)
    ).all()
    partners = {
        p.id: p
        for p in db.scalars(
            select(Partner).where(Partner.id.in_({d.partner_id for d in rows}))
        ).all()
    }
    out = []
    for d in rows:
        p = partners.get(d.partner_id)
        out.append(DeliveryHistoryOut(
            id=d.id,
            partner_name=p.name if p else "Unknown sender",
            partner_kind=p.kind if p else "",
            category=d.category,
            title_meta=d.title_meta,
            sent_by=d.sent_by or "",
            files=d.files_expected or 0,
            status=d.status,
            created_at=aware(d.created_at).isoformat(),
            decided_at=aware(d.decided_at).isoformat() if d.decided_at else None,
        ))
    return out


@router.get(
    "/inbox/{delivery_id}/files/{file_id}/content", response_model=DeliveryFileContentOut
)
def download_delivery_file(
    delivery_id: str,
    file_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> DeliveryFileContentOut:
    d = _pending_delivery(db, user, delivery_id)
    a = db.get(DeliveryAttachment, file_id)
    if a is None or a.delivery_id != d.id or not a.complete:
        raise HTTPException(status_code=404, detail="not found")
    if a.content_format == delivery_files.STREAM_V1:
        # The content is in chunks; fetching chunk 0 is what gets logged.
        return DeliveryFileContentOut(id=a.id, content=None, **_delivery_stream_fields(a))
    record_event(
        db, user.id, "inbox.file_opened", {"delivery_id": d.id, "file_id": a.id}
    )
    return DeliveryFileContentOut(
        id=a.id,
        content=Sealed(
            ciphertext=_b64(a.content_ciphertext),
            nonce=_b64(a.content_nonce),
            wrapped_dek=_b64(a.content_wrapped_dek),
        ),
    )


@router.get("/inbox/{delivery_id}/files/{file_id}/chunks/{index}", response_class=Response)
def download_delivery_chunk(
    delivery_id: str,
    file_id: str,
    index: int,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    """One sealed chunk of a chunked delivery file, as raw bytes (ADR-023
    Addendum B). Works even with the switch off, so files already delivered
    still open. Fetching chunk 0 is logged as the file being opened."""
    d = _pending_delivery(db, user, delivery_id)
    a = db.get(DeliveryAttachment, file_id)
    if (a is None or a.delivery_id != d.id or not a.complete
            or a.content_format != delivery_files.STREAM_V1 or not 0 <= index < a.chunk_count):
        raise HTTPException(status_code=404, detail="not found")
    data = get_store().get(db, a.storage_key or "", index)
    if data is None:
        raise HTTPException(status_code=404, detail="not found")
    if index == 0:
        record_event(
            db, user.id, "inbox.file_opened", {"delivery_id": d.id, "file_id": a.id}
        )
    return Response(content=data, media_type="application/octet-stream",
                    headers={"Cache-Control": "no-store"})


@router.post("/inbox/{delivery_id}/accept", response_model=RecordOut, status_code=201)
def accept_delivery(
    delivery_id: str,
    body: InboxAcceptIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> RecordOut:
    d = _pending_delivery(db, user, delivery_id)
    member = require_membership(db, user, body.family_id)
    if member.role not in {"owner", "member"}:
        raise HTTPException(status_code=403, detail="forbidden")
    partner = db.get(Partner, d.partner_id)
    allowed = set(partner.allowed_categories or []) if partner else {d.category}

    if body.record_id is not None:
        # The app opened the delivery and saved it as its own record, files
        # included (ADR-005 F2, ADR-017); only close the delivery. The
        # vendor's ciphertext is erased with it, never copied.
        rec = db.get(Record, body.record_id)
        if rec is None or rec.owner_user_id != user.id or rec.family_id != body.family_id:
            raise HTTPException(status_code=404, detail="record not found")
        # The customer may file it elsewhere, but only where this partner
        # is allowed to send.
        if rec.category not in allowed:
            raise HTTPException(status_code=422, detail="category not allowed for this partner")
        erase(db, d, "accepted")
        d.record_id = rec.id
        db.commit()
        record_event(
            db,
            user.id,
            "inbox.accepted",
            {"delivery_id": d.id, "record_id": rec.id, "partner_id": d.partner_id,
             "resealed_on_device": True},
        )
        return _serialize(db, user, rec)

    # Older app builds: the server copies the sealed fields. Files can't be
    # copied this way (they must be re-sealed to their new place on the
    # device), so those builds are asked to update.
    if _files_received(db, d.id):
        raise HTTPException(
            status_code=409, detail="update Tijori to save documents that include files"
        )
    key = _owner_key(db, user.id)
    rec = Record(
        family_id=body.family_id,
        category=d.category,
        subtype_meta=d.subtype_meta,
        title_meta=d.title_meta or (partner.name if partner else ""),
        owner_user_id=user.id,
    )
    db.add(rec)
    db.flush()
    insert_encrypted_fields(db, rec, [SealedField(**f) for f in d.fields], key)
    erase(db, d, "accepted")
    d.record_id = rec.id
    db.commit()
    record_event(
        db,
        user.id,
        "inbox.accepted",
        {"delivery_id": d.id, "record_id": rec.id, "partner_id": d.partner_id},
    )
    return _serialize(db, user, rec)


@router.post("/inbox/{delivery_id}/reject", status_code=204, response_class=Response)
def reject_delivery(
    delivery_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    d = _pending_delivery(db, user, delivery_id)
    erase(db, d, "rejected")
    db.commit()
    record_event(
        db, user.id, "inbox.rejected", {"delivery_id": d.id, "partner_id": d.partner_id}
    )
    return Response(status_code=204)
