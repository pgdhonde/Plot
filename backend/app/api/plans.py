"""The account's plan, and Google Play and App Store subscriptions (ADR-018)."""
from __future__ import annotations

import base64
import binascii
import json
import logging

from fastapi import APIRouter, Body, Depends, Header, HTTPException, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.core.config import get_settings
from app.core.db import get_db
from app.core.ratelimit import limiter
from app.models import ApplePurchase, PlayPurchase, User
from app.services import apple_notifications, app_store, google_play, play_cancel, plans
from app.services.audit import record_event

router = APIRouter()
log = logging.getLogger("tijori.play")
apple_log = logging.getLogger("tijori.apple")

VERIFY_PER_HOUR = 30
# Apple's notifications, per client address per minute (Apple sends from a
# few addresses; a flood from anywhere else is cut off).
APPLE_NOTIFICATIONS_PER_MINUTE = 120


@router.get("/plan")
def my_plan(user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> dict:
    """The plan, its limits, usage and every plan's limits (for the plans
    page). ``enforced`` false: no limits apply and the app hides pricing."""
    out = plans.summary(db, user)
    db.commit()
    return out


@router.get("/plan/public")
def plans_public() -> dict:
    """Whether plans are switched on, before anyone signs in: the app shows
    the free-trial notice at sign-up (which the server then requires) and
    the plan pages only when they are; and whether deleting an account in
    the app cancels its Google Play subscription (ADR-018 decision 11), for
    the Delete account screen. Nothing about any account."""
    return {
        "enforced": plans.enforced(),
        "trial_days": get_settings().trial_days,
        "play_cancel_on_delete": play_cancel.enabled(),
        # ADR-018 phase 5: whether the iPhone app sells plans through Apple.
        "apple_iap": app_store.enabled(),
    }


@router.get("/plan/grace")
def grace(user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> dict:
    """For "Choose what to keep" (ADR-018 phase 3): the owner's records and
    files by id, and what the plan keeps. 409 when nothing is waiting."""
    out = plans.grace_view(db, user)
    db.commit()
    return out


class KeepIn(BaseModel):
    records: list[str] = Field(default_factory=list, max_length=5000)
    files: list[str] = Field(default_factory=list, max_length=10000)


@router.put("/plan/keep")
def keep(body: KeepIn, user: User = Depends(get_current_user),
         db: Session = Depends(get_db)) -> dict:
    """Replace the records and files the owner keeps during the grace
    period. The server checks them against the plan."""
    out = plans.set_keep_choices(db, user, body.records, body.files)
    db.commit()
    return out


@router.get("/plan/preview")
def preview(plan: str, user: User = Depends(get_current_user),
            db: Session = Depends(get_db)) -> dict:
    """What moving to [plan] would delete, for the downgrade warning."""
    out = plans.downgrade_preview(db, user, plan)
    db.commit()
    return out


class PlayPurchaseIn(BaseModel):
    product_id: str = Field(max_length=64)
    purchase_token: str = Field(min_length=10, max_length=4096)


def _ask_google(purchase_token: str) -> dict:
    try:
        return google_play.client.get_subscription(purchase_token)
    except google_play.PlayNotConfigured:
        raise HTTPException(status_code=503, detail="Buying plans isn't available yet.") from None
    except google_play.PlayError:
        raise HTTPException(
            status_code=503, detail="Google Play can't be reached. Try again in a minute."
        ) from None


@router.post("/plan/play/verify")
def verify_play_purchase(
    body: PlayPurchaseIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """The app sends a purchase (or a restored one); the server checks it with
    Google and sets the plan. Safe to repeat."""
    limiter.hit(f"play-verify:{user.id}", VERIFY_PER_HOUR, window_seconds=3600)
    if body.product_id not in google_play.PRODUCTS:
        raise HTTPException(status_code=422, detail="unknown subscription")
    h = plans.token_hash(body.purchase_token)
    owner = db.scalars(select(PlayPurchase.user_id).where(PlayPurchase.token_hash == h)).first()
    if owner is not None and owner != user.id:
        raise HTTPException(status_code=409,
                            detail="This purchase belongs to another Tijori account.")

    sub = _ask_google(body.purchase_token)
    line = (sub.get("lineItems") or [{}])[0]
    if line.get("productId") != body.product_id:
        raise HTTPException(status_code=422, detail="This purchase is for another plan.")
    account = (sub.get("externalAccountIdentifiers") or {}).get("obfuscatedExternalAccountId")
    if account != plans.play_account_id(user):
        # Bought while signed in to another Tijori account, or not ours.
        raise HTTPException(status_code=409,
                            detail="This purchase belongs to another Tijori account.")

    row = plans.record_play_subscription(db, user, body.purchase_token, sub)
    db.commit()
    if (sub.get("acknowledgementState") == "ACKNOWLEDGEMENT_STATE_PENDING"
            and row.state in google_play.ENTITLED):
        # Google refunds purchases not acknowledged within 3 days. The app
        # acknowledges too, so a failure here isn't fatal.
        try:
            google_play.client.acknowledge(body.product_id, body.purchase_token)
        except google_play.PlayError:
            log.warning("acknowledging a Play purchase failed; the app will retry")
    record_event(db, user.id, "plan.purchase", {
        "product_id": row.product_id, "state": row.state, "purchase_id": row.id,
    })
    out = plans.summary(db, user)
    db.commit()
    return out


@router.post("/plan/play/notifications", status_code=204, response_class=Response)
def play_notification(
    envelope: dict = Body(...),
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> Response:
    """Google's real-time developer notifications (Pub/Sub push). The message
    only says *which* subscription changed; its state is always fetched from
    Google. Answers 204 once handled (or ignored), so Pub/Sub stops retrying,
    and 503 when Google can't be asked, so it retries."""
    try:
        google_play.client.verify_push(authorization)
    except google_play.PlayNotConfigured:
        raise HTTPException(status_code=503, detail="not configured") from None
    except PermissionError:
        raise HTTPException(status_code=401, detail="unauthorised") from None
    try:
        data = json.loads(base64.b64decode(envelope["message"]["data"]))
    except (ValueError, KeyError, TypeError, binascii.Error):
        log.warning("unreadable Play notification ignored")
        return Response(status_code=204)
    if data.get("packageName") != get_settings().play_package_name:
        return Response(status_code=204)
    if "testNotification" in data:
        log.info("Play test notification received")
        return Response(status_code=204)

    note = data.get("subscriptionNotification") or data.get("voidedPurchaseNotification") or {}
    token = note.get("purchaseToken")
    if not token:
        return Response(status_code=204)
    row = db.scalars(
        select(PlayPurchase).where(PlayPurchase.token_hash == plans.token_hash(token))
    ).first()
    if row is None:
        # Not yet sent by the app; it will be when the app checks it.
        return Response(status_code=204)
    user = db.get(User, row.user_id)
    if user is None:
        return Response(status_code=204)
    try:
        sub = google_play.client.get_subscription(token)
    except google_play.PlayError:
        raise HTTPException(status_code=503, detail="Google Play can't be reached") from None
    plans.record_play_subscription(db, user, token, sub)
    db.commit()
    record_event(db, user.id, "plan.play_notification", {
        "purchase_id": row.id, "state": row.state,
        "type": note.get("notificationType", "voided"),
    })
    return Response(status_code=204)


# =============================================================================
# Apple in-app purchase (ADR-018 phase 5)
# =============================================================================


class AppleTransactionIn(BaseModel):
    # The JWS StoreKit gives the app for a transaction.
    signed_transaction: str = Field(min_length=20, max_length=20000)


def _apple_on() -> None:
    if not app_store.enabled():
        raise HTTPException(status_code=404, detail="Not found")


def _apple_subscription(tx, env: str) -> app_store.Subscription:
    try:
        return app_store.client.subscription(tx, env)
    except app_store.AppleNotConfigured:
        raise HTTPException(status_code=503, detail="Buying plans isn't available yet.") from None
    except app_store.AppleRefused:
        raise HTTPException(status_code=422,
                            detail="This purchase couldn't be checked with Apple.") from None
    except app_store.AppleError:
        raise HTTPException(status_code=503,
                            detail="Apple can't be reached. Try again in a minute.") from None


@router.post("/plan/apple/verify")
def verify_apple_purchase(
    body: AppleTransactionIn,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> dict:
    """The iPhone app sends a transaction after a purchase, a Restore, or at
    start; the server verifies Apple's signature, asks Apple for the
    subscription's current state, and sets the plan. Safe to repeat."""
    _apple_on()
    limiter.hit(f"apple-verify:{user.id}", VERIFY_PER_HOUR, window_seconds=3600)
    try:
        tx, env = app_store.client.transaction(body.signed_transaction)
    except app_store.AppleRefused:
        raise HTTPException(status_code=422,
                            detail="This purchase couldn't be checked with Apple.") from None
    if tx.productId not in google_play.PRODUCTS or not tx.originalTransactionId:
        raise HTTPException(status_code=422, detail="unknown subscription")

    family = tx.inAppOwnershipType == app_store.InAppOwnershipType.FAMILY_SHARED
    if not family and (tx.appAccountToken or "").lower() != app_store.account_token(user.id):
        # Bought while signed in to another Tijori account, or not ours.
        raise HTTPException(status_code=409,
                            detail="This purchase belongs to another Tijori account.")
    key = app_store.purchase_key(tx.originalTransactionId, family, tx.appTransactionId)
    owner = db.scalars(select(ApplePurchase.user_id).where(ApplePurchase.key_hash == key)).first()
    if owner is not None and owner != user.id:
        # A purchase, or a family member's share, is tied to the first account.
        raise HTTPException(status_code=409,
                            detail="This purchase belongs to another Tijori account.")

    sub = _apple_subscription(tx, env)
    row = plans.record_apple_subscription(db, user, key, sub)
    db.commit()
    record_event(db, user.id, "plan.purchase", {
        "store": "apple", "product_id": row.product_id, "state": row.state,
        "purchase_id": row.id, "family_shared": row.family_shared,
        "environment": row.environment,
    })
    out = plans.summary(db, user)
    db.commit()
    return out


@router.post("/plan/apple/notifications")
def apple_notification(request: Request, envelope: dict = Body(...),
                       db: Session = Depends(get_db)) -> Response:
    """App Store Server Notifications, version 2. Only Apple-signed payloads
    are accepted; the subscription's state is always fetched from Apple.
    Answers 200 once handled (or ignored), so Apple stops retrying, and 503
    when Apple can't be asked, so it retries."""
    _apple_on()
    ip = request.client.host if request.client else "unknown"
    limiter.hit(f"apple-notify-ip:{ip}", APPLE_NOTIFICATIONS_PER_MINUTE)
    signed = envelope.get("signedPayload")
    if not isinstance(signed, str) or not 20 <= len(signed) <= 100_000:
        raise HTTPException(status_code=400, detail="bad request")
    try:
        outcome = apple_notifications.handle(db, signed)
    except app_store.AppleRefused:
        raise HTTPException(status_code=401, detail="unauthorised") from None
    except app_store.AppleError:
        raise HTTPException(status_code=503, detail="Apple can't be reached") from None
    apple_log.info("Apple notification %s", outcome)
    return Response(status_code=200)
