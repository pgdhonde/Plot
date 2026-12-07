"""Consent ledger, DPDP rights, AI privacy gateway, audit (R20-R23, R29)."""
from __future__ import annotations

import base64

from fastapi import APIRouter, Depends, HTTPException, Request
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
from app.services import consent_ledger as ledger
from app.services.attachment_shares import drop_wraps_for_keys
from app.services.audit import record_event, verify_chain
from app.services.keys import trusted_key

router = APIRouter()


# ---- Consent ledger (ADR-015) ----
@router.post("/consent", status_code=201)
def record_consent(
    body: ConsentIn,
    request: Request,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """Record one consent choice. Saved before the app moves on: an error
    here means nothing was recorded and the app keeps the person on the
    screen."""
    purpose, action = ledger.normalise(body.purpose, body.action)
    if purpose not in ledger.CLIENT_PURPOSES:
        raise HTTPException(status_code=422, detail="unknown purpose")
    if action == "superseded":
        raise HTTPException(status_code=422, detail="unknown action")
    if action == "withdrawn" and not ledger.PURPOSES[purpose]["user_can_withdraw"]:
        raise HTTPException(
            status_code=422,
            detail="This consent can only be withdrawn by deleting your account.",
        )
    notice_hash = ledger.check_notice(purpose, body.notice_version, body.notice_hash)
    channel, app_version = ledger.client_info(request)
    entry = ledger.append(
        db,
        account_id=user.id,
        email=user.email,
        purpose=purpose,
        action=action,
        notice_version=body.notice_version,
        notice_hash=notice_hash,
        affirmative_action=body.affirmative_action,
        channel=channel,
        app_version=app_version,
    )
    db.commit()
    record_event(db, user.id, "consent." + action, {"purpose": purpose, "event": entry.id})
    return {"event_id": entry.id, "purpose_id": purpose, "action": action}


@router.get("/consent")
def list_consent(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    """This account's consent history, newest first."""
    rows = db.scalars(
        select(ConsentLedger)
        .where(ConsentLedger.user_id == user.id)
        .order_by(ConsentLedger.seq.desc())
        .limit(500)
    ).all()
    recipients = {
        u.id: u.email
        for u in db.scalars(
            select(User).where(
                User.id.in_({r.recipient_account_id for r in rows if r.recipient_account_id})
            )
        ).all()
    }
    return [
        {
            "event_id": r.id,
            "purpose_id": r.purpose,
            "action": r.action,
            "notice_version": r.notice_version,
            "affirmative_action": r.affirmative_action,
            "data_categories": list(r.data_categories or []),
            "channel": r.channel,
            "app_version": r.app_version,
            "event_timestamp": r.at_iso or r.at.isoformat(),
            "recipient": recipients.get(r.recipient_account_id or ""),
            "supersedes_event_id": r.supersedes_event_id,
            # The share or partner connection the event is about (ADR-017
            # slice 2: Partners → Privacy & Consent).
            "relationship_id": r.share_grant_id,
        }
        for r in rows
    ]


@router.get("/consent/status")
def consent_status(
    user: User = Depends(get_current_user), db: Session = Depends(get_db)
) -> list[dict]:
    """Where each consent stands now, and whether it's on the current
    notice version."""
    return ledger.status_for(db, user.id)


def has_valid_consent(db: Session, user_id: str, purpose: str) -> bool:
    """True when the latest event for [purpose] is a grant."""
    row = ledger.latest(db, user_id, purpose)
    return row is not None and row.action == "granted"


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
