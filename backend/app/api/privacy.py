"""Consent ledger, DPDP rights, AI privacy gateway, audit (R20-R23, R29)."""
from __future__ import annotations

import base64

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.db import get_db
from app.models import (
    ConsentLedger,
    ObjectCrypto,
    Record,
    User,
    UserKey,
    WrappedDEK,
)
from app.schemas import AIRequestIn, ConsentIn
from app.services.attachment_shares import drop_wraps_for_keys
from app.services.audit import record_event, verify_chain
from app.services.keys import trusted_key

router = APIRouter()


# ---- Consent ledger (append-only) ----
@router.post("/consent", status_code=201)
def record_consent(
    body: ConsentIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    entry = ConsentLedger(
        user_id=user.id,
        purpose=body.purpose,
        notice_version=body.notice_version,
        action=body.action,
    )
    db.add(entry)
    db.commit()
    record_event(db, user.id, "consent." + body.action, {"purpose": body.purpose})
    return {"id": entry.id, "purpose": entry.purpose, "action": entry.action}


@router.get("/consent")
def list_consent(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    rows = db.scalars(
        select(ConsentLedger).where(ConsentLedger.user_id == user.id).order_by(ConsentLedger.at)
    ).all()
    return [
        {"purpose": r.purpose, "action": r.action, "notice_version": r.notice_version,
         "at": r.at.isoformat()}
        for r in rows
    ]


def has_valid_consent(db: Session, user_id: str, purpose: str) -> bool:
    rows = db.scalars(
        select(ConsentLedger)
        .where(ConsentLedger.user_id == user_id, ConsentLedger.purpose == purpose)
        .order_by(ConsentLedger.at)
    ).all()
    state = False
    for r in rows:
        state = r.action == "grant"
    return state


# ---- DPDP rights: export & erase ----
@router.post("/privacy/export")
def export_data(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    """Machine-readable export: metadata + client-decryptable protected data."""
    recs = db.scalars(
        select(Record).where(Record.owner_user_id == user.id)
    ).all()
    key = trusted_key(db, user.id)
    out = []
    for rec in recs:
        fields = []
        for f in rec.fields:
            crypto = db.get(ObjectCrypto, f.crypto_id)
            wd = None
            if key:
                wd = db.scalars(
                    select(WrappedDEK).where(
                        WrappedDEK.crypto_id == f.crypto_id, WrappedDEK.user_key_id == key.id
                    )
                ).first()
            fields.append(
                {
                    "field_key": f.field_key,
                    "ciphertext": base64.b64encode(f.ciphertext).decode(),
                    "nonce": base64.b64encode(crypto.nonce).decode(),
                    "wrapped_dek": base64.b64encode(wd.wrapped_dek).decode() if wd else None,
                }
            )
        out.append(
            {"id": rec.id, "category": rec.category, "title_meta": rec.title_meta, "fields": fields}
        )
    record_event(db, user.id, "privacy.export", {"records": len(out)})
    return {"user": user.email, "records": out, "note": "protected data decryptable only on device"}


@router.post("/privacy/erase")
def erase_data(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    """Erase key material so protected data becomes cryptographically unrecoverable."""
    keys = db.scalars(select(UserKey).where(UserKey.user_id == user.id)).all()
    drop_wraps_for_keys(db, [k.id for k in keys])  # files shared with them (ADR-013)
    for k in keys:
        db.delete(k)
    user.status = "erased"
    db.commit()
    record_event(db, user.id, "privacy.erase", {"keys_deleted": len(keys)})
    return {"erased": True, "keys_deleted": len(keys),
            "note": "wrapped DEKs are now unopenable; protected data is unrecoverable"}


# ---- AI privacy gateway (R23) ----
@router.post("/ai/invoke")
def ai_invoke(
    body: AIRequestIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> dict:
    """Purpose check + classification before any AI processing.

    Protected plaintext is never sent to server-side AI without explicit
    consent; on-device classification is processed locally by the client.
    """
    if body.classification not in {"metadata", "consented", "on-device"}:
        raise HTTPException(status_code=422, detail="unknown classification")

    if body.needs_protected_plaintext and body.classification != "on-device":
        if not has_valid_consent(db, user.id, body.purpose):
            record_event(
                db, user.id, "ai.denied",
                {"purpose": body.purpose, "reason": "no consent for protected plaintext"},
            )
            raise HTTPException(
                status_code=403, detail="protected plaintext requires explicit consent"
            )

    record_event(
        db, user.id, "ai.invoke",
        {"purpose": body.purpose, "classification": body.classification,
         "on_device": body.classification == "on-device"},
    )
    return {"allowed": True, "classification": body.classification, "purpose": body.purpose}


# ---- Audit (read-only, tamper-evident) ----
@router.get("/audit/verify")
def audit_verify(_: User = Depends(get_current_user), db: Session = Depends(get_db)) -> dict:
    return {"intact": verify_chain(db)}
