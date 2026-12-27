"""Delete a user's account and everything they created (DPDP erasure, R21).

What is deleted:
- every record the user owns, with its encrypted fields, wrapped keys,
  attachments, activities (with evidence), instructions, guided plans,
  continuity notes, links, shares and emergency rules;
- families where the user is the only member (with their people list);
  in families that have other members, the user just leaves;
- everything else tied to the account: keys, devices, device list, backup
  codes, recovery and device-link sessions, recovery package, Tijori ID,
  check-in answers, inbox deliveries, shares received, preferences, plan.

In families that stay (other members remain), the family keeps its own
data: tasks assigned to or approved by the user stay, without them;
instructions they wrote on others' records stay, credited to the record's
owner (like the people list they added).

What is kept: the consent ledger (ADR-015: kept for the legal retention
period) and the hash-chained audit log. Removing events would break the
tamper check; events hold ids, categories and counts, never record content.
The deletion itself is logged with counts only.

Every column that points at a user must be handled here: a test checks the
list (tests/test_delete_account.py), since PostgreSQL refuses to delete a
user something still points at.
"""
from __future__ import annotations

from sqlalchemy import delete, or_, select, update
from sqlalchemy.orm import Session

from app.models import (
    AccountCryptoProfile,
    AccountPlan,
    ApplePurchase,
    PlanKeepChoice,
    PlayPurchase,
    Activity,
    CheckinAnswer,
    ContinuityInstruction,
    DeviceKey,
    DeviceList,
    EmergencyRequest,
    EmergencyRule,
    Family,
    FamilyContact,
    FamilyMember,
    FlowRun,
    LinkSession,
    NotificationPreference,
    ObjectCrypto,
    PartnerConnection,
    PartnerDelivery,
    PushToken,
    Record,
    RecordAttachment,
    RecordField,
    RecordInstruction,
    RecordLink,
    RecoveryCode,
    RecoveryPackage,
    RecoverySession,
    ReminderDispatch,
    ShareGrant,
    SignupVerification,
    TijoriHandle,
    User,
    UserKey,
    WrappedDEK,
)
from app.services.attachment_shares import drop_wraps_for_attachments, drop_wraps_for_keys
from app.services import stream_files, support
from app.services.audit import record_event


def _delete_crypto(db: Session, crypto_ids: list[str]) -> None:
    ids = [c for c in crypto_ids if c]
    if not ids:
        return
    db.execute(delete(WrappedDEK).where(WrappedDEK.crypto_id.in_(ids)))
    db.execute(delete(ObjectCrypto).where(ObjectCrypto.id.in_(ids)))


def delete_records(db: Session, record_ids: list[str]) -> None:
    """Delete records and everything tied to them. The caller commits."""
    if not record_ids:
        return
    field_crypto = list(
        db.scalars(select(RecordField.crypto_id).where(RecordField.record_id.in_(record_ids)))
    )
    activity_crypto = [
        c
        for row in db.execute(
            select(Activity.crypto_id, Activity.evidence_crypto_id).where(
                Activity.record_id.in_(record_ids)
            )
        )
        for c in row
    ]
    instruction_crypto = list(
        db.scalars(
            select(RecordInstruction.crypto_id).where(RecordInstruction.record_id.in_(record_ids))
        )
    )
    continuity_crypto = list(
        db.scalars(
            select(ContinuityInstruction.crypto_id).where(
                ContinuityInstruction.record_id.in_(record_ids)
            )
        )
    )
    rule_ids = list(
        db.scalars(select(EmergencyRule.id).where(EmergencyRule.record_id.in_(record_ids)))
    )

    db.execute(delete(RecordField).where(RecordField.record_id.in_(record_ids)))
    # Check-in answers (anyone's) that opened these tasks keep the answer.
    db.execute(
        update(CheckinAnswer)
        .where(
            CheckinAnswer.activity_id.in_(
                select(Activity.id).where(Activity.record_id.in_(record_ids))
            )
        )
        .values(activity_id=None)
    )
    db.execute(delete(Activity).where(Activity.record_id.in_(record_ids)))
    # After the activities: their steps point at the instruction.
    db.execute(delete(RecordInstruction).where(RecordInstruction.record_id.in_(record_ids)))
    db.execute(
        delete(ContinuityInstruction).where(ContinuityInstruction.record_id.in_(record_ids))
    )
    _delete_crypto(
        db, field_crypto + activity_crypto + instruction_crypto + continuity_crypto
    )

    if rule_ids:
        db.execute(delete(EmergencyRequest).where(EmergencyRequest.rule_id.in_(rule_ids)))
        db.execute(delete(EmergencyRule).where(EmergencyRule.id.in_(rule_ids)))
    drop_wraps_for_attachments(
        db, select(RecordAttachment.id).where(RecordAttachment.record_id.in_(record_ids))
    )
    # ADR-023: chunks of stream files, and unfinished uploads to these records.
    stream_files.queue_attachment_chunks(
        db, select(RecordAttachment.id).where(RecordAttachment.record_id.in_(record_ids))
    )
    stream_files.drop_sessions_for_records(db, record_ids)
    db.execute(delete(RecordAttachment).where(RecordAttachment.record_id.in_(record_ids)))
    db.execute(delete(FlowRun).where(FlowRun.record_id.in_(record_ids)))
    db.execute(delete(ShareGrant).where(ShareGrant.record_id.in_(record_ids)))
    db.execute(
        delete(RecordLink).where(
            or_(RecordLink.from_record.in_(record_ids), RecordLink.to_record.in_(record_ids))
        )
    )
    # Accepted inbox deliveries keep their history, not the record id.
    db.execute(
        update(PartnerDelivery)
        .where(PartnerDelivery.record_id.in_(record_ids))
        .values(record_id=None)
    )
    db.execute(delete(Record).where(Record.id.in_(record_ids)))


def delete_account(db: Session, user: User) -> dict[str, int]:
    """Delete `user` and everything they created. Returns counts for the log."""
    user_id, email = user.id, user.email

    # 1. Everything the user created.
    own_records = list(db.scalars(select(Record.id).where(Record.owner_user_id == user_id)))
    delete_records(db, own_records)

    # 2. Families: delete when the user is the only member, otherwise leave.
    families_deleted = 0
    memberships = db.scalars(select(FamilyMember).where(FamilyMember.user_id == user_id)).all()
    for m in memberships:
        others = db.scalars(
            select(FamilyMember).where(
                FamilyMember.family_id == m.family_id, FamilyMember.user_id != user_id
            )
        ).all()
        if others:
            # The people list stays with the family; credit a remaining member.
            successor = next((o for o in others if o.role == "owner"), others[0])
            for c in db.scalars(
                select(FamilyContact).where(
                    FamilyContact.family_id == m.family_id, FamilyContact.added_by == user_id
                )
            ).all():
                c.added_by = successor.user_id
            db.delete(m)
        else:
            leftover = list(
                db.scalars(select(Record.id).where(Record.family_id == m.family_id))
            )
            delete_records(db, leftover)
            db.execute(delete(CheckinAnswer).where(CheckinAnswer.family_id == m.family_id))
            # The people list's private notes are sealed objects of their own.
            contact_crypto = list(
                db.scalars(
                    select(FamilyContact.details_crypto_id).where(
                        FamilyContact.family_id == m.family_id
                    )
                )
            )
            db.execute(delete(FamilyContact).where(FamilyContact.family_id == m.family_id))
            _delete_crypto(db, contact_crypto)
            db.delete(m)
            db.flush()
            family = db.get(Family, m.family_id)
            if family is not None:
                db.delete(family)
            families_deleted += 1

    # 3. Things others shared with or sent to this user.
    key_ids = list(db.scalars(select(UserKey.id).where(UserKey.user_id == user_id)))
    if key_ids:
        db.execute(delete(WrappedDEK).where(WrappedDEK.user_key_id.in_(key_ids)))
        # Files shared with them (ADR-013).
        drop_wraps_for_keys(db, key_ids)
    db.execute(delete(ShareGrant).where(ShareGrant.recipient_user_id == user_id))
    received_rules = list(
        db.scalars(select(EmergencyRule.id).where(EmergencyRule.recipient_user_id == user_id))
    )
    if received_rules:
        db.execute(delete(EmergencyRequest).where(EmergencyRequest.rule_id.in_(received_rules)))
        db.execute(delete(EmergencyRule).where(EmergencyRule.id.in_(received_rules)))
    db.execute(delete(EmergencyRequest).where(EmergencyRequest.requester_user_id == user_id))
    # ADR-017: files waiting in their inbox, then the deliveries, then their
    # answers to partners (the consent ledger keeps the decisions).
    # Chunked files' chunks are queued for removal too (ADR-023 Addendum B).
    from app.services import delivery_files  # noqa: PLC0415

    delivery_files.delete_files(
        db, select(PartnerDelivery.id).where(PartnerDelivery.recipient_user_id == user_id)
    )
    db.execute(delete(PartnerDelivery).where(PartnerDelivery.recipient_user_id == user_id))
    # ADR-017 slice 3: what they shared with firms and what firms asked for.
    from app.services import partner_shares  # noqa: PLC0415

    partner_shares.on_account_deleted(db, user_id)
    db.execute(delete(PartnerConnection).where(PartnerConnection.user_id == user_id))
    # ADR-017 slice 2: formal grievances and rights requests are kept for 3
    # years without the account id; other messages and firm reports go.
    support.on_account_deleted(db, user_id)
    # Files they uploaded to other people's records are theirs too.
    drop_wraps_for_attachments(
        db, select(RecordAttachment.id).where(RecordAttachment.uploaded_by == user_id)
    )
    stream_files.queue_attachment_chunks(
        db, select(RecordAttachment.id).where(RecordAttachment.uploaded_by == user_id)
    )
    db.execute(delete(RecordAttachment).where(RecordAttachment.uploaded_by == user_id))
    # ADR-023: their unfinished uploads, to any record.
    stream_files.drop_sessions_for_user(db, user_id)

    # 4. Their part in families that stay: the family keeps its tasks and
    # instructions, without this user.
    db.execute(
        update(Activity).where(Activity.assignee_user_id == user_id).values(assignee_user_id=None)
    )
    db.execute(update(Activity).where(Activity.approved_by == user_id).values(approved_by=None))
    db.execute(
        update(RecordInstruction)
        .where(RecordInstruction.created_by == user_id)
        .values(
            created_by=select(Record.owner_user_id)
            .where(Record.id == RecordInstruction.record_id)
            .scalar_subquery()
        )
    )

    # 5. Account data. The consent ledger is not touched (ADR-015): its rows
    # stay for the legal retention period.
    for model in (
        UserKey,
        DeviceKey,
        AccountCryptoProfile,
        RecoveryPackage,
        TijoriHandle,
        NotificationPreference,
        ReminderDispatch,
        PushToken,
        AccountPlan,
        PlayPurchase,
        ApplePurchase,
        DeviceList,
        RecoveryCode,
        RecoverySession,
        LinkSession,
        CheckinAnswer,
    ):
        db.execute(delete(model).where(model.user_id == user_id))
    db.execute(delete(PlanKeepChoice).where(PlanKeepChoice.owner_user_id == user_id))
    db.execute(delete(SignupVerification).where(SignupVerification.email == email))
    db.delete(user)
    db.commit()

    counts = {"records_deleted": len(own_records), "families_deleted": families_deleted}
    # Ids only: the account row (with email) is gone.
    record_event(db, None, "account.deleted", {"user_id": user_id, **counts})
    return counts
