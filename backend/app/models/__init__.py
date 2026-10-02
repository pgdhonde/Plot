"""SQLAlchemy models for the zero-knowledge data model (see design.md §3)."""
from __future__ import annotations

import uuid
from datetime import datetime, timezone

from sqlalchemy import (
    JSON,
    Boolean,
    DateTime,
    ForeignKey,
    Integer,
    LargeBinary,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.db import Base


def _uuid() -> str:
    return uuid.uuid4().hex


def _now() -> datetime:
    return datetime.now(timezone.utc)


class User(Base):
    __tablename__ = "users"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    email: Mapped[str] = mapped_column(String, unique=True, index=True)
    password_hash: Mapped[str] = mapped_column(String)
    display_name: Mapped[str] = mapped_column(String, default="")
    status: Mapped[str] = mapped_column(String, default="active")
    totp_secret: Mapped[str | None] = mapped_column(String, nullable=True)
    mfa_enabled: Mapped[bool] = mapped_column(Boolean, default=False)
    failed_logins: Mapped[int] = mapped_column(Integer, default=0)
    locked_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class UserKey(Base):
    """Device recipient key. Server stores ONLY public key + wrapped private blob."""

    __tablename__ = "user_keys"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    version: Mapped[int] = mapped_column(Integer, default=1)
    alg: Mapped[str] = mapped_column(String, default="ECC-P256+AES-256-GCM")
    public_key: Mapped[bytes] = mapped_column(LargeBinary)
    wrapped_private_key: Mapped[bytes] = mapped_column(LargeBinary)  # opaque to server
    kdf_salt: Mapped[bytes] = mapped_column(LargeBinary)
    kdf: Mapped[str] = mapped_column(String, default="argon2id")
    active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class Family(Base):
    __tablename__ = "families"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    name_meta: Mapped[str] = mapped_column(String)  # non-sensitive label
    region: Mapped[str] = mapped_column(String, default="IN")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class FamilyMember(Base):
    __tablename__ = "family_members"
    __table_args__ = (UniqueConstraint("family_id", "user_id", name="uq_family_user"),)
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    family_id: Mapped[str] = mapped_column(ForeignKey("families.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    role: Mapped[str] = mapped_column(String, default="member")  # owner|member|adviser|viewer
    attributes: Mapped[dict] = mapped_column(JSON, default=dict)
    joined_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class ObjectCrypto(Base):
    """Crypto descriptor for one protected object. Enables crypto agility."""

    __tablename__ = "object_crypto"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    alg: Mapped[str] = mapped_column(String, default="AES-256-GCM")
    dek_wrap_alg: Mapped[str] = mapped_column(String, default="ECIES-P256")
    key_version: Mapped[int] = mapped_column(Integer, default=1)
    nonce: Mapped[bytes] = mapped_column(LargeBinary)
    checksum: Mapped[str] = mapped_column(String, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class WrappedDEK(Base):
    """A DEK wrapped to one recipient key. Server never stores a plaintext DEK."""

    __tablename__ = "wrapped_deks"
    __table_args__ = (UniqueConstraint("crypto_id", "user_key_id", name="uq_crypto_key"),)
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    crypto_id: Mapped[str] = mapped_column(ForeignKey("object_crypto.id"), index=True)
    user_key_id: Mapped[str] = mapped_column(ForeignKey("user_keys.id"), index=True)
    wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)  # opaque to server
    key_version: Mapped[int] = mapped_column(Integer, default=1)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class Record(Base):
    __tablename__ = "records"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    family_id: Mapped[str] = mapped_column(ForeignKey("families.id"), index=True)
    category: Mapped[str] = mapped_column(String, index=True)
    subtype_meta: Mapped[str] = mapped_column(String, default="")
    title_meta: Mapped[str] = mapped_column(String, default="")  # non-sensitive label
    owner_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    sensitivity: Mapped[str] = mapped_column(String, default="protected")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), default=_now, onupdate=_now
    )
    fields: Mapped[list[RecordField]] = relationship(
        back_populates="record", cascade="all, delete-orphan"
    )


class RecordField(Base):
    __tablename__ = "record_fields"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    field_key: Mapped[str] = mapped_column(String)
    ciphertext: Mapped[bytes] = mapped_column(LargeBinary)  # opaque to server
    crypto_id: Mapped[str] = mapped_column(ForeignKey("object_crypto.id"))
    sensitivity: Mapped[str] = mapped_column(String, default="protected")
    record: Mapped[Record] = relationship(back_populates="fields")


class RecordLink(Base):
    __tablename__ = "record_links"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    from_record: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    to_record: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    topic: Mapped[str] = mapped_column(String, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class Activity(Base):
    __tablename__ = "activities"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    kind: Mapped[str] = mapped_column(String)  # Task|Alert|Risk|Notification
    priority: Mapped[str] = mapped_column(String, default="Medium")
    due: Mapped[str | None] = mapped_column(String, nullable=True)
    assignee_meta: Mapped[str] = mapped_column(String, default="")
    status: Mapped[str] = mapped_column(String, default="Open")
    title_meta: Mapped[str] = mapped_column(String, default="")
    ciphertext: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    crypto_id: Mapped[str | None] = mapped_column(ForeignKey("object_crypto.id"), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class ContinuityInstruction(Base):
    __tablename__ = "continuity_instructions"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    trigger: Mapped[str] = mapped_column(String)
    ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    crypto_id: Mapped[str] = mapped_column(ForeignKey("object_crypto.id"))
    helper_meta: Mapped[str] = mapped_column(String, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class ShareGrant(Base):
    __tablename__ = "share_grants"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    recipient_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    field_scope: Mapped[list] = mapped_column(JSON, default=list)
    expires_at: Mapped[str | None] = mapped_column(String, nullable=True)
    status: Mapped[str] = mapped_column(String, default="active")  # default: private->explicit
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class EmergencyRule(Base):
    __tablename__ = "emergency_rules"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    recipient_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    verification: Mapped[str] = mapped_column(String, default="time-delay")
    delay_hours: Mapped[int] = mapped_column(Integer, default=24)
    field_scope: Mapped[list] = mapped_column(JSON, default=list)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class EmergencyRequest(Base):
    __tablename__ = "emergency_requests"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    rule_id: Mapped[str] = mapped_column(ForeignKey("emergency_rules.id"), index=True)
    requester_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    status: Mapped[str] = mapped_column(String, default="pending")  # pending|released|denied
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    resolved_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class FlowRun(Base):
    __tablename__ = "flow_runs"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    variant: Mapped[str] = mapped_column(String)
    scenario: Mapped[str] = mapped_column(String, default="")
    steps: Mapped[dict] = mapped_column(JSON, default=dict)
    authority: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class ConsentLedger(Base):
    __tablename__ = "consent_ledger"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    purpose: Mapped[str] = mapped_column(String, index=True)
    notice_version: Mapped[str] = mapped_column(String, default="1.0")
    action: Mapped[str] = mapped_column(String)  # grant|withdraw
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class AuditEvent(Base):
    __tablename__ = "audit_events"
    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    actor_user_id: Mapped[str | None] = mapped_column(String, nullable=True)
    type: Mapped[str] = mapped_column(String, index=True)
    detail: Mapped[dict] = mapped_column(JSON, default=dict)
    prev_hash: Mapped[str] = mapped_column(String, default="")
    hash: Mapped[str] = mapped_column(String, default="")
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    at_iso: Mapped[str] = mapped_column(String, default="")
