"""SQLAlchemy models for the zero-knowledge data model (see design.md §3)."""

from __future__ import annotations



import uuid

from datetime import datetime, timezone



from sqlalchemy import (

    JSON,

    Boolean,

    DateTime,

    BigInteger,

    ForeignKey,

    Identity,

    Integer,

    LargeBinary,

    Text,

    String,


    UniqueConstraint,
    Index,
    text,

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

    mobile: Mapped[str | None] = mapped_column(
        String(20),
        unique=True,
        index=True,
        nullable=True,
    )

    email_verified: Mapped[bool] = mapped_column(
        Boolean,
        default=False,
        nullable=False,
    )

    mobile_verified: Mapped[bool] = mapped_column(
        Boolean,
        default=False,
        nullable=False,
    )

    password_hash: Mapped[str] = mapped_column(String)

    # Tokens issued before this are refused: a password reset signs out every
    # other device.
    password_changed_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )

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

    dek_wrap_alg: Mapped[str] = mapped_column(String, default="X25519+HKDF-SHA256+AES-256-GCM")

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

    # --- Family instructions & workflow (ADR-001). All optional/additive. ---
    instruction_id: Mapped[str | None] = mapped_column(
        ForeignKey("record_instructions.id"), nullable=True, index=True
    )
    step_order: Mapped[int] = mapped_column(Integer, default=0)
    # planned|assigned|doing|waiting|evidence|review|done; kept in step with
    # status (done <-> Done) so older clients keep working.
    stage: Mapped[str] = mapped_column(String(16), default="planned")
    assignee_user_id: Mapped[str | None] = mapped_column(
        ForeignKey("users.id"), nullable=True, index=True
    )
    helper_contact_id: Mapped[str | None] = mapped_column(
        ForeignKey("family_contacts.id"), nullable=True
    )
    # Category ids that must be reviewed first, and those acknowledged.
    requires_meta: Mapped[list] = mapped_column(JSON, default=list)
    reviewed_meta: Mapped[list] = mapped_column(JSON, default=list)
    # Evidence note, sealed on the device.
    evidence_ciphertext: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    evidence_crypto_id: Mapped[str | None] = mapped_column(
        ForeignKey("object_crypto.id"), nullable=True
    )
    approved_by: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True)
    approved_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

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

    # Why it was shared, from a fixed list (ADR-001); "" for older shares.
    purpose: Mapped[str] = mapped_column(String(24), default="")

    # Attached files shared with the recipient (ADR-013); [] = details only.
    attachment_scope: Mapped[list] = mapped_column(JSON, default=list)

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
    """ADR-015: one row per consent event; rows are only ever added. A
    database trigger refuses UPDATE and DELETE (except purging rows past the
    legal retention period), and each row is hash-chained to the previous
    one (``seq`` order).

    Column names kept from before ADR-015: ``id`` is the event ID,
    ``user_id`` the account ID (a plain stored ID, not a foreign key, so
    deleting an account leaves its rows), ``purpose`` the purpose ID and
    ``at`` the event time (UTC)."""

    __tablename__ = "consent_ledger"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)

    seq: Mapped[int] = mapped_column(BigInteger, Identity(), unique=True)

    user_id: Mapped[str] = mapped_column(String, index=True)

    subject_code: Mapped[str] = mapped_column(String(64), default="", index=True)

    purpose: Mapped[str] = mapped_column(String, index=True)

    action: Mapped[str] = mapped_column(String)  # granted|refused|withdrawn|superseded

    notice_version: Mapped[str] = mapped_column(String, default="")

    notice_hash: Mapped[str] = mapped_column(String(64), default="")

    affirmative_action: Mapped[str] = mapped_column(String(32), default="")

    data_categories: Mapped[list] = mapped_column(JSON, default=list)

    recipient_account_id: Mapped[str | None] = mapped_column(String, nullable=True)

    recipient_code: Mapped[str | None] = mapped_column(String(64), nullable=True)

    # Sharing: the share this event is about.
    share_grant_id: Mapped[str | None] = mapped_column(String, nullable=True, index=True)

    channel: Mapped[str] = mapped_column(String(16), default="unknown")

    app_version: Mapped[str] = mapped_column(String(32), default="")

    supersedes_event_id: Mapped[str | None] = mapped_column(String, nullable=True)

    prev_hash: Mapped[str] = mapped_column(String(64), default="")

    event_hash: Mapped[str] = mapped_column(String(64), default="")

    # The exact UTC timestamp string that was hashed.
    at_iso: Mapped[str] = mapped_column(String(40), default="")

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



class AccountCryptoProfile(Base):

    """

    Long-term account encryption identity.



    The server stores:

    - account public key

    - AES-256-GCM encrypted account private key



    The server NEVER stores:

    - plaintext private key

    - User Root Key (URK)

    - Recovery Key

    """



    __tablename__ = "account_crypto_profiles"



    id: Mapped[str] = mapped_column(

        String,

        primary_key=True,

        default=_uuid,

    )



    user_id: Mapped[str] = mapped_column(

        ForeignKey("users.id"),

        unique=True,

        index=True,

    )



    version: Mapped[int] = mapped_column(

        Integer,

        default=2,

    )



    key_alg: Mapped[str] = mapped_column(

        String,

        default="X25519",

    )



    private_key_wrap_alg: Mapped[str] = mapped_column(

        String,

        default="AES-256-GCM",

    )



    public_key: Mapped[bytes] = mapped_column(

        LargeBinary,

    )



    encrypted_private_key: Mapped[bytes] = mapped_column(

        LargeBinary,

    )



    private_key_nonce: Mapped[bytes] = mapped_column(

        LargeBinary,

    )
    # ADR-007: the account's signing key (Ed25519) for the device list. Set
    # once; the private half is locked with the root key on the device.
    signing_public_key: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    encrypted_signing_private_key: Mapped[bytes | None] = mapped_column(
        LargeBinary, nullable=True
    )
    signing_private_key_nonce: Mapped[bytes | None] = mapped_column(
        LargeBinary, nullable=True
    )



    created_at: Mapped[datetime] = mapped_column(

        DateTime(timezone=True),

        default=_now,

    )



    updated_at: Mapped[datetime] = mapped_column(

        DateTime(timezone=True),

        default=_now,

        onupdate=_now,

    )





class DeviceKey(Base):

    """

    One cryptographic identity per trusted device.



    Each phone/laptop/tablet gets its own X25519 key pair.



    Only the public key and a URK envelope are stored server-side.

    Device private keys remain on the device.

    """



    __tablename__ = "device_keys"



    id: Mapped[str] = mapped_column(

        String,

        primary_key=True,

        default=_uuid,

    )



    user_id: Mapped[str] = mapped_column(

        ForeignKey("users.id"),

        index=True,

    )



    device_name: Mapped[str] = mapped_column(

        String,

        default="",

    )



    device_public_key: Mapped[bytes] = mapped_column(

        LargeBinary,

    )



    wrapped_urk: Mapped[bytes] = mapped_column(

        LargeBinary,

    )



    wrapped_urk_nonce: Mapped[bytes] = mapped_column(

        LargeBinary,

    )



    wrap_alg: Mapped[str] = mapped_column(

        String,

        default="X25519+HKDF-SHA256+AES-256-GCM",

    )



    status: Mapped[str] = mapped_column(

        String,

        default="active",

    )



    created_at: Mapped[datetime] = mapped_column(

        DateTime(timezone=True),

        default=_now,

    )



    last_seen_at: Mapped[datetime | None] = mapped_column(

        DateTime(timezone=True),

        nullable=True,

    )



    revoked_at: Mapped[datetime | None] = mapped_column(

        DateTime(timezone=True),

        nullable=True,

    )
    # app | browser | browser-temporary (ADR-008). Temporary browsers keep
    # nothing and are removed when their 12-hour sign-in ends.
    kind: Mapped[str] = mapped_column(String(24), default="app")





class RecoveryPackage(Base):

    """

    Zero-knowledge recovery package.



    The server stores an encrypted/wrapped copy of the User Root Key.



    The Recovery Key itself is NEVER uploaded.

    """



    __tablename__ = "recovery_packages"



    id: Mapped[str] = mapped_column(

        String,

        primary_key=True,

        default=_uuid,

    )



    user_id: Mapped[str] = mapped_column(

        ForeignKey("users.id"),

        unique=True,

        index=True,

    )



    wrapped_urk: Mapped[bytes] = mapped_column(

        LargeBinary,

    )



    nonce: Mapped[bytes] = mapped_column(

        LargeBinary,

    )



    wrap_alg: Mapped[str] = mapped_column(

        String,

        default="AES-256-GCM",

    )



    version: Mapped[int] = mapped_column(

        Integer,

        default=1,

    )



    created_at: Mapped[datetime] = mapped_column(

        DateTime(timezone=True),

        default=_now,

    )



    updated_at: Mapped[datetime] = mapped_column(

        DateTime(timezone=True),

        default=_now,

        onupdate=_now,

    )


class SignupVerification(Base):
    """Temporary state for email/mobile verification during signup."""

    __tablename__ = "signup_verifications"

    id: Mapped[str] = mapped_column(
        String,
        primary_key=True,
        default=_uuid,
    )

    email: Mapped[str] = mapped_column(
        String,
        index=True,
        nullable=False,
    )

    mobile: Mapped[str] = mapped_column(
        String(20),
        index=True,
        nullable=False,
    )

    display_name: Mapped[str] = mapped_column(
        String,
        default="",
        nullable=False,
    )

    password_hash: Mapped[str] = mapped_column(
        String,
        nullable=False,
    )

    email_otp_hash: Mapped[str | None] = mapped_column(
        String,
        nullable=True,
    )

    mobile_otp_hash: Mapped[str | None] = mapped_column(
        String,
        nullable=True,
    )

    email_verified: Mapped[bool] = mapped_column(
        Boolean,
        default=False,
        nullable=False,
    )

    mobile_verified: Mapped[bool] = mapped_column(
        Boolean,
        default=False,
        nullable=False,
    )

    email_otp_expires_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )

    mobile_otp_expires_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True),
        nullable=True,
    )

    email_attempts: Mapped[int] = mapped_column(
        Integer,
        default=0,
        nullable=False,
    )

    mobile_attempts: Mapped[int] = mapped_column(
        Integer,
        default=0,
        nullable=False,
    )

    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=_now,
        nullable=False,
    )

# =============================================================================
# Partner (vendor) document delivery
# =============================================================================


class TijoriHandle(Base):
    """The public address (Tijori ID) a user shares with partners.

    Every user gets one when encryption is set up and can't replace it; they
    can only pause partner requests (ADR-022). Only Tijori support replaces
    an ID (old row inactive, new row active). Kept separate from `users` so
    partners never learn the user's email or internal id.
    """

    __tablename__ = "tijori_handles"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    handle: Mapped[str] = mapped_column(String(32), unique=True, index=True)
    active: Mapped[bool] = mapped_column(Boolean, default=True)
    # Paused: partners can't connect, fetch the key or deliver (ADR-022).
    paused: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    revoked_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class Partner(Base):
    """A vetted vendor (builder, bank, insurer, utility) allowed to deliver."""

    __tablename__ = "partners"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    name: Mapped[str] = mapped_column(String)
    kind: Mapped[str] = mapped_column(String, default="")
    # Only the SHA-256 of the high-entropy secret is stored; the key is shown
    # once at creation time.
    key_prefix: Mapped[str] = mapped_column(String(16), unique=True, index=True)
    key_hash: Mapped[str] = mapped_column(String(64))
    # Categories this partner may deliver into (least privilege).
    allowed_categories: Mapped[list] = mapped_column(JSON, default=list)
    status: Mapped[str] = mapped_column(String, default="active")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # ADR-017 slice 2: the firm's directory entry, entered by the Tijori team
    # (update-partner) and shown to connected customers as "Details given by
    # the firm". Business contacts only.
    contact_phone: Mapped[str] = mapped_column(String(40), default="")
    contact_email: Mapped[str] = mapped_column(String(120), default="")
    website: Mapped[str] = mapped_column(String(200), default="")
    address: Mapped[str] = mapped_column(String(300), default="")
    privacy_contact: Mapped[str] = mapped_column(String(200), default="")
    grievance_contact: Mapped[str] = mapped_column(String(200), default="")
    # ADR-017 slice 3: the firm's X25519 public key, which customers' phones
    # encrypt shares to. The private key stays with the firm; Tijori never
    # receives it. none → unconfirmed (registered) → confirmed (checked with
    # the firm by the Tijori team). A new key goes back to unconfirmed.
    enc_public_key: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    enc_key_version: Mapped[int] = mapped_column(Integer, default=0)
    enc_key_status: Mapped[str] = mapped_column(String(16), default="none")
    enc_key_registered_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    enc_key_confirmed_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    # ADR-017 slice 4: firms behind a partner portal. A portal has key_url
    # (set only by `set-partner-portal`). Each firm is its own row with
    # parent_id = the portal and external_id = the portal's Firm-Id; it has
    # no usable API key of its own, so only the portal's key with the firm
    # headers acts for it.
    parent_id: Mapped[str | None] = mapped_column(
        ForeignKey("partners.id"), nullable=True, index=True
    )
    external_id: Mapped[str] = mapped_column(String(40), default="")
    key_url: Mapped[str] = mapped_column(String(300), default="")
    previous_name: Mapped[str] = mapped_column(String(100), default="")
    renamed_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    # ADR-023 Addendum A: file formats the firm's software reads, set with
    # PUT /partner/capabilities. Empty = "whole-v1" only. Firms behind a
    # portal use the portal's list unless they have their own.
    file_formats: Mapped[list] = mapped_column(JSON, default=list)

    __table_args__ = (
        # One row per Firm-Id per portal, even if two calls race.
        Index(
            "uq_partners_parent_external", "parent_id", "external_id", unique=True,
            postgresql_where=text("parent_id IS NOT NULL"),
        ),
    )


class PartnerStaffKey(Base):
    """A staff member's X25519 public key at a firm behind a portal
    (ADR-017 slice 4). Made and kept on the staff member's device; Tijori
    fetches the public half from the portal's key address and never
    accepts it from the API. active → removed (gone from the portal's
    list). A key_id whose key changes counts as a new key."""

    __tablename__ = "partner_staff_keys"
    __table_args__ = (UniqueConstraint("partner_id", "key_id"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"), index=True)
    key_id: Mapped[str] = mapped_column(String(64))
    public_key: Mapped[bytes] = mapped_column(LargeBinary)
    version: Mapped[int] = mapped_column(Integer, default=1)
    status: Mapped[str] = mapped_column(String(16), default="active")
    # At most one active key per firm: the firm head, who receives a
    # customer's shares while no staff is assigned to them.
    is_head: Mapped[bool] = mapped_column(Boolean, default=False)
    first_seen_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    changed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    removed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class PartnerDelivery(Base):
    """Encrypted payload waiting in a user's inbox.

    Fields are sealed on the vendor side to the recipient's account public key
    using the same envelope as client-encrypted record fields, so the server
    only ever holds ciphertext.
    """

    __tablename__ = "partner_deliveries"
    __table_args__ = (UniqueConstraint("partner_id", "idempotency_key"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"), index=True)
    recipient_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    idempotency_key: Mapped[str] = mapped_column(String(128))
    category: Mapped[str] = mapped_column(String)
    subtype_meta: Mapped[str] = mapped_column(String, default="")
    title_meta: Mapped[str] = mapped_column(String, default="")
    # [{field_key, ciphertext, nonce, wrapped_dek, key_version}] — base64 strings.
    # Cleared once the delivery is accepted or rejected (data minimisation).
    fields: Mapped[list] = mapped_column(JSON, default=list)
    status: Mapped[str] = mapped_column(String, default="pending", index=True)
    record_id: Mapped[str | None] = mapped_column(String, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # ADR-017: files sent with the delivery. While fewer than this have
    # arrived the delivery is "uploading" and the customer doesn't see it.
    files_expected: Mapped[int] = mapped_column(Integer, default=0)
    # When the "will be deleted soon" reminder was sent (once per delivery).
    reminded_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # ADR-017 slice 2. The staff member who sent it, as the partner names
    # them (readable by the server; not verified by Tijori).
    sent_by: Mapped[str] = mapped_column(String(100), default="")
    # Who the delivery is for, sealed to the customer like a field
    # ({ciphertext, nonce, wrapped_dek, key_version}); the server can't read
    # it. Erased with the fields.
    for_person: Mapped[dict | None] = mapped_column(JSON, nullable=True)


class PartnerConnection(Base):
    """A customer's answer to a partner who wants to work with them (ADR-017).

    pending → active (accepted) / declined / blocked; active → disconnected.
    Blocked partners can't deliver or ask again. The consent ledger keeps
    each decision (purpose ``partner_connection``).
    """

    __tablename__ = "partner_connections"
    __table_args__ = (UniqueConstraint("partner_id", "user_id"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    status: Mapped[str] = mapped_column(String(16), default="pending", index=True)
    requested_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    # ADR-017 slice 4: for a firm behind a portal, the key_ids of the staff
    # the firm assigned to this customer; shares are sealed only to them.
    staff_key_ids: Mapped[list] = mapped_column(JSON, default=list)


class DeliveryAttachment(Base):
    """A file a partner sent with a delivery (ADR-017), sealed on the
    partner's side to the customer's account key. Name and content are
    sealed separately, as for record files. Erased when the delivery is
    accepted, rejected or expires; on accept the customer's device saves its
    own copy as a normal record file.
    """

    __tablename__ = "delivery_attachments"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    delivery_id: Mapped[str] = mapped_column(ForeignKey("partner_deliveries.id"), index=True)
    kind: Mapped[str] = mapped_column(String(32), default="document")
    mime_type: Mapped[str] = mapped_column(String(100), default="application/octet-stream")
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)
    name_ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    name_nonce: Mapped[bytes] = mapped_column(LargeBinary)
    name_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    content_ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    content_nonce: Mapped[bytes] = mapped_column(LargeBinary)
    content_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # ADR-023 Addendum B: a file the firm sends in chunks ("stream-v1");
    # content_ciphertext and content_nonce are then empty and the chunks are
    # in the file store under storage_key. complete is false until every
    # chunk has arrived; the delivery stays "uploading" until then.
    content_format: Mapped[str] = mapped_column(String(16), default="whole-v1")
    chunk_size: Mapped[int] = mapped_column(Integer, default=0)
    chunk_count: Mapped[int] = mapped_column(Integer, default=0)
    stream_header: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    storage_key: Mapped[str | None] = mapped_column(String(80), nullable=True)
    complete: Mapped[bool] = mapped_column(Boolean, default=True)


class DeliveryFileChunk(Base):
    """A chunk of a delivery file that has arrived (ADR-023 Addendum B)."""

    __tablename__ = "delivery_file_chunks"

    file_id: Mapped[str] = mapped_column(ForeignKey("delivery_attachments.id"), primary_key=True)
    chunk_index: Mapped[int] = mapped_column(Integer, primary_key=True)


class PartnerUploadDay(Base):
    """Bytes a firm started uploading into customers' inboxes on one UTC day
    (ADR-023 Addendum B4). Given back only when an unfinished upload is
    cancelled or expires."""

    __tablename__ = "partner_upload_days"

    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"), primary_key=True)
    day: Mapped[str] = mapped_column(String(10), primary_key=True)  # YYYY-MM-DD, UTC
    bytes_started: Mapped[int] = mapped_column(BigInteger, default=0)


class PartnerRequest(Base):
    """A firm asking a customer for documents (ADR-017 slice 3).

    Item names, the reason and who it's for are sealed by the firm to the
    customer's key; the server sees only the purpose code, item count,
    categories and dates. open → partly_answered → answered / declined;
    also expired, or withdrawn when the connection ends.
    """

    __tablename__ = "partner_requests"

    id: Mapped[str] = mapped_column(String, primary_key=True)  # chosen by the firm
    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    purpose: Mapped[str] = mapped_column(String(24))
    # [{id, category_code, subtype_code, category, subtype, name: sealed}]
    items: Mapped[list] = mapped_column(JSON, default=list)
    # item id -> "declined" or the id of the share that answered it.
    answers: Mapped[dict] = mapped_column(JSON, default=dict)
    reason: Mapped[dict | None] = mapped_column(JSON, nullable=True)  # sealed
    for_person: Mapped[dict | None] = mapped_column(JSON, nullable=True)  # sealed
    due_date: Mapped[str] = mapped_column(String(10))  # YYYY-MM-DD
    status: Mapped[str] = mapped_column(String(16), default="open", index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class PartnerShare(Base):
    """Items a customer shared with a firm (ADR-017 slice 3).

    A snapshot: the customer's phone encrypted a fresh copy of each item to
    the firm's confirmed key, bound to this share. uploading (files still
    arriving; the firm can't see it) → active → revoked / expired /
    abandoned. When it ends, the encrypted items are erased and only this
    row and the access log stay (as history).
    """

    __tablename__ = "partner_shares"

    id: Mapped[str] = mapped_column(String, primary_key=True)  # chosen by the phone
    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    request_id: Mapped[str | None] = mapped_column(
        ForeignKey("partner_requests.id"), nullable=True, index=True
    )
    request_item_ids: Mapped[list] = mapped_column(JSON, default=list)
    category: Mapped[str] = mapped_column(String)
    purpose: Mapped[str] = mapped_column(String(24))
    access_days: Mapped[int] = mapped_column(Integer, default=30)
    firm_key_version: Mapped[int] = mapped_column(Integer)
    notice_version: Mapped[str] = mapped_column(String(32), default="")
    # [{field_key, ciphertext, nonce, wrapped_dek}], sealed to the firm key.
    # For a firm behind a portal (ADR-017 slice 4) each value has instead
    # "wraps": [{key_id, wrapped_dek}], one per staff key below.
    fields: Mapped[list] = mapped_column(JSON, default=list)
    # ADR-017 slice 4: [{key_id, public_key}] the phone sealed to; empty
    # for a direct partner.
    staff_keys: Mapped[list] = mapped_column(JSON, default=list)
    note: Mapped[dict | None] = mapped_column(JSON, nullable=True)  # sealed to the firm
    files_expected: Mapped[int] = mapped_column(Integer, default=0)
    status: Mapped[str] = mapped_column(String(16), default="uploading", index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class PartnerShareFile(Base):
    """A file in a share: name and content sealed separately to the firm."""

    __tablename__ = "partner_share_files"

    id: Mapped[str] = mapped_column(String, primary_key=True)  # chosen by the phone
    share_id: Mapped[str] = mapped_column(ForeignKey("partner_shares.id"), index=True)
    kind: Mapped[str] = mapped_column(String(32), default="document")
    mime_type: Mapped[str] = mapped_column(String(100), default="application/octet-stream")
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)
    name_ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    name_nonce: Mapped[bytes] = mapped_column(LargeBinary)
    name_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    content_ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    content_nonce: Mapped[bytes] = mapped_column(LargeBinary)
    content_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    # ADR-017 slice 4: for a firm behind a portal, [{key_id, wrapped_dek}]
    # per staff key (the *_wrapped_dek columns are then empty).
    name_wraps: Mapped[list | None] = mapped_column(JSON, nullable=True)
    content_wraps: Mapped[list | None] = mapped_column(JSON, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # ADR-023 Addendum A: a file over 10 MB is sealed in chunks
    # ("stream-v1"); content_ciphertext and content_nonce are then empty and
    # the chunks are in the file store under storage_key. complete is false
    # until every chunk has arrived; the share stays "uploading" until then.
    content_format: Mapped[str] = mapped_column(String(16), default="whole-v1")
    chunk_size: Mapped[int] = mapped_column(Integer, default=0)
    chunk_count: Mapped[int] = mapped_column(Integer, default=0)
    stream_header: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    storage_key: Mapped[str | None] = mapped_column(String(80), nullable=True)
    complete: Mapped[bool] = mapped_column(Boolean, default=True)


class PartnerShareFileChunk(Base):
    """A chunk of a share file that has arrived (ADR-023 Addendum A)."""

    __tablename__ = "partner_share_file_chunks"

    file_id: Mapped[str] = mapped_column(ForeignKey("partner_share_files.id"), primary_key=True)
    chunk_index: Mapped[int] = mapped_column(Integer, primary_key=True)


class PartnerAccessLog(Base):
    """Every time a firm fetched a share or one of its files, written by
    Tijori itself (the firm doesn't report it). Shown to the customer."""

    __tablename__ = "partner_access_log"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    share_id: Mapped[str] = mapped_column(ForeignKey("partner_shares.id"), index=True)
    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"))
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    action: Mapped[str] = mapped_column(String(24))  # opened | file_downloaded
    file_id: Mapped[str | None] = mapped_column(String, nullable=True)
    at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class PartnerReport(Base):
    """A customer's report about a partner firm (ADR-017 slice 2). Deleted
    with the customer's account."""

    __tablename__ = "partner_reports"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    partner_id: Mapped[str] = mapped_column(ForeignKey("partners.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    reason: Mapped[str] = mapped_column(String(32))
    note: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


# =============================================================================
# Messages and rights requests to Tijori (ADR-017 slice 2)
# =============================================================================
#
# Readable by Tijori's team by design: the app says so before sending. When
# the account is deleted, formal grievances and rights requests are kept for
# three years as a legal record (user_id cleared, email kept); everything
# else is deleted with the account.


class SupportThread(Base):
    __tablename__ = "support_threads"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    # MSG-xxxxxx, shown to the customer and used by the support commands.
    reference: Mapped[str] = mapped_column(String(16), unique=True, index=True)
    user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    email: Mapped[str] = mapped_column(String(320))
    # general | privacy | grievance | partner
    kind: Mapped[str] = mapped_column(String(16))
    subject: Mapped[str] = mapped_column(String(120))
    # The firm a "partner" message is about, if any.
    partner_id: Mapped[str | None] = mapped_column(ForeignKey("partners.id"), nullable=True)
    # sent | received | responded | resolved
    status: Mapped[str] = mapped_column(String(16), default="sent", index=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # Set when the account is deleted and this is kept as a legal record.
    retain_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class SupportMessage(Base):
    __tablename__ = "support_messages"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    thread_id: Mapped[str] = mapped_column(ForeignKey("support_threads.id"), index=True)
    # customer | tijori
    sender: Mapped[str] = mapped_column(String(16))
    body: Mapped[str] = mapped_column(Text)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class RightsRequest(Base):
    __tablename__ = "rights_requests"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    # DP-xxxxxx
    reference: Mapped[str] = mapped_column(String(16), unique=True, index=True)
    user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), nullable=True, index=True)
    email: Mapped[str] = mapped_column(String(320))
    # access | correction | erasure | nomination
    right: Mapped[str] = mapped_column(String(16))
    details: Mapped[str] = mapped_column(Text, default="")
    # sent | received | responded | resolved
    status: Mapped[str] = mapped_column(String(16), default="sent", index=True)
    response: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    retain_until: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


# =============================================================================
# Encrypted attachments (bills, deeds, photos)
# =============================================================================


class RecordAttachment(Base):
    """A file attached to a record, encrypted on the device.

    The file name and the content are sealed separately (each with its own
    DEK) so listing attachments never requires downloading content. Only the
    MIME type, size and kind are visible to the server.

    Content is kept in the database for portability; in production move
    `content_ciphertext` to object storage and keep a reference here.
    """

    __tablename__ = "record_attachments"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    uploaded_by: Mapped[str] = mapped_column(ForeignKey("users.id"))
    kind: Mapped[str] = mapped_column(String(32), default="document")
    mime_type: Mapped[str] = mapped_column(String(100), default="application/octet-stream")
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)

    name_ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    name_nonce: Mapped[bytes] = mapped_column(LargeBinary)
    name_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)

    content_ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    content_nonce: Mapped[bytes] = mapped_column(LargeBinary)
    content_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)

    key_version: Mapped[int] = mapped_column(Integer, default=1)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)

    # ADR-023: "whole-v1" (content above) or "stream-v1" (content_ciphertext
    # and content_nonce empty; the chunks are in the file store under
    # storage_key, and stream_header is the file's 45-byte header).
    content_format: Mapped[str] = mapped_column(String(16), default="whole-v1")
    chunk_size: Mapped[int] = mapped_column(Integer, default=0)
    chunk_count: Mapped[int] = mapped_column(Integer, default=0)
    stream_header: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    storage_key: Mapped[str | None] = mapped_column(String(80), nullable=True)


class UploadSession(Base):
    """A stream file being uploaded, chunk by chunk (ADR-023).

    Holds everything the finished file will have except the chunks, which
    go to the file store as they arrive. Dropped after
    `stream_upload_hours` if never finished."""

    __tablename__ = "upload_sessions"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    attachment_id: Mapped[str] = mapped_column(String, unique=True)
    storage_key: Mapped[str] = mapped_column(String(80), unique=True)
    kind: Mapped[str] = mapped_column(String(32))
    mime_type: Mapped[str] = mapped_column(String(100))
    size_bytes: Mapped[int] = mapped_column(Integer)
    chunk_size: Mapped[int] = mapped_column(Integer)
    chunk_count: Mapped[int] = mapped_column(Integer)
    name_ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    name_nonce: Mapped[bytes] = mapped_column(LargeBinary)
    name_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    content_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    stream_header: Mapped[bytes] = mapped_column(LargeBinary)
    key_version: Mapped[int] = mapped_column(Integer, default=2)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True)


class UploadSessionChunk(Base):
    """One chunk that arrived for an upload session (ADR-023)."""

    __tablename__ = "upload_session_chunks"

    session_id: Mapped[str] = mapped_column(ForeignKey("upload_sessions.id"), primary_key=True)
    chunk_index: Mapped[int] = mapped_column(Integer, primary_key=True)


class StoredChunk(Base):
    """A stream file's chunk kept in the database (TIJORI_FILE_STORE=db:
    tests and local use). With "s3" this table stays empty."""

    __tablename__ = "stored_chunks"

    storage_key: Mapped[str] = mapped_column(String(80), primary_key=True)
    chunk_index: Mapped[int] = mapped_column(Integer, primary_key=True)
    data: Mapped[bytes] = mapped_column(LargeBinary)


class StoredFileDeletion(Base):
    """Chunks to remove from the file store: queued in the same transaction
    that deletes the file's row, removed straight after and by the daily
    job (ADR-023)."""

    __tablename__ = "stored_file_deletions"

    storage_key: Mapped[str] = mapped_column(String(80), primary_key=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class AttachmentWrap(Base):
    """A file's name and content DEKs wrapped to a share recipient (ADR-013).

    Made on the owner's device; the server cannot unwrap either.
    """

    __tablename__ = "attachment_wraps"
    __table_args__ = (UniqueConstraint("attachment_id", "user_key_id"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    attachment_id: Mapped[str] = mapped_column(
        ForeignKey("record_attachments.id"), index=True
    )
    user_key_id: Mapped[str] = mapped_column(ForeignKey("user_keys.id"), index=True)
    name_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    content_wrapped_dek: Mapped[bytes] = mapped_column(LargeBinary)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


# =============================================================================
# Reminders & notifications
# =============================================================================


class NotificationPreference(Base):
    """Per-user notification choices. No row means the defaults."""

    __tablename__ = "notification_preferences"

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True)
    # Daily email when something is overdue or due within 3 days. Counts
    # only: titles are encrypted and never leave the user's devices.
    email_summary: Mapped[bool] = mapped_column(Boolean, default=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class ReminderDispatch(Base):
    """One row per reminder sent, so a re-run never sends it twice."""

    __tablename__ = "reminder_dispatches"
    __table_args__ = (UniqueConstraint("user_id", "kind", "sent_on"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    kind: Mapped[str] = mapped_column(String(32))
    sent_on: Mapped[str] = mapped_column(String(10))  # YYYY-MM-DD
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


# =============================================================================
# People: family members and trusted contacts
# =============================================================================


class FamilyContact(Base):
    """Someone the family may share records with.

    Being on this list grants no access by itself; records are shared one
    at a time. The person may not have a Tijori account yet ("pending");
    sharing becomes possible once they sign up.
    """

    __tablename__ = "family_contacts"
    __table_args__ = (UniqueConstraint("family_id", "email"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    family_id: Mapped[str] = mapped_column(ForeignKey("families.id"), index=True)
    email: Mapped[str] = mapped_column(String, index=True)
    name: Mapped[str] = mapped_column(String(80), default="")
    relation: Mapped[str] = mapped_column(String(16))  # family | trusted
    relationship: Mapped[str] = mapped_column(String(40), default="")
    added_by: Mapped[str] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # Private details (phone, notes, expected fee and days), sealed on the
    # device of whoever wrote them (ADR-001).
    details_ciphertext: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    details_crypto_id: Mapped[str | None] = mapped_column(
        ForeignKey("object_crypto.id"), nullable=True
    )


class RecordInstruction(Base):
    """What the family wants done with a record (ADR-001).

    The instruction, its reason, precaution and decision status are sealed on
    the owner's device. The server keeps only the record, author and the
    review date (for reminders).
    """

    __tablename__ = "record_instructions"
    __table_args__ = (UniqueConstraint("record_id", name="uq_instruction_record"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    record_id: Mapped[str] = mapped_column(ForeignKey("records.id"), index=True)
    created_by: Mapped[str] = mapped_column(ForeignKey("users.id"))
    ciphertext: Mapped[bytes] = mapped_column(LargeBinary)
    crypto_id: Mapped[str] = mapped_column(ForeignKey("object_crypto.id"))
    review_on: Mapped[str | None] = mapped_column(String(10), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class CheckinAnswer(Base):
    """One daily family check-in answer (ADR-001). No free text."""

    __tablename__ = "checkin_answers"
    __table_args__ = (
        UniqueConstraint("user_id", "family_id", "day", name="uq_checkin_day"),
    )

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    family_id: Mapped[str] = mapped_column(ForeignKey("families.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    day: Mapped[str] = mapped_column(String(10))
    category_id: Mapped[str] = mapped_column(String(40), default="")
    answer: Mapped[str] = mapped_column(String(16))  # covered | check
    activity_id: Mapped[str | None] = mapped_column(
        ForeignKey("activities.id"), nullable=True
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class PushToken(Base):
    """A device's Firebase Cloud Messaging token, for event notifications."""

    __tablename__ = "push_tokens"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    token: Mapped[str] = mapped_column(String(4096), unique=True)
    platform: Mapped[str] = mapped_column(String(16), default="android")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    last_seen_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


# =============================================================================
# Recovery with backup codes (ADR-006)
# =============================================================================


class RecoveryCode(Base):
    """One backup code's locked copy of the user's root key (URK).

    The code itself never reaches the server: the device sends a one-way
    lookup ID derived from it and the URK locked with a key derived from it.
    A used code's copy is deleted (one-time codes).
    """

    __tablename__ = "recovery_codes"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    lookup_id: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    wrapped_urk: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    nonce: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)
    wrap_alg: Mapped[str] = mapped_column(
        String, default="HKDF-SHA256+AES-256-GCM/backup-code-v1"
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    used_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class RecoverySession(Base):
    """A recovery in progress on a new device (ADR-006): the email and SMS
    codes sent, then a short-lived token that allows fetching one backup
    code's locked copy and enrolling the device. Codes and token are stored
    only as HMACs."""

    __tablename__ = "recovery_sessions"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    email_otp_hash: Mapped[str] = mapped_column(String)
    mobile_otp_hash: Mapped[str] = mapped_column(String)
    otp_expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    otp_attempts: Mapped[int] = mapped_column(Integer, default=0)
    token_hash: Mapped[str | None] = mapped_column(String, nullable=True)
    token_expires_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    completed_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class DeviceList(Base):
    """The latest device list signed by one of the account's devices
    (ADR-007 Part 2). Devices verify it; the server only checks and keeps it."""

    __tablename__ = "device_lists"

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True)
    version: Mapped[int] = mapped_column(Integer, default=0)
    payload: Mapped[str] = mapped_column(Text, default="")
    signature: Mapped[bytes] = mapped_column(LargeBinary, default=b"")
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class LinkSession(Base):
    """A new device waiting to be linked from a trusted one (ADR-007 Part 3)."""

    __tablename__ = "link_sessions"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    device_id: Mapped[str] = mapped_column(String(64))
    device_name: Mapped[str] = mapped_column(String, default="")
    device_public_key: Mapped[bytes] = mapped_column(LargeBinary)
    code_hash: Mapped[str] = mapped_column(String(64), index=True)
    # pending | approved | collected | expired
    status: Mapped[str] = mapped_column(String(16), default="pending")
    # The root key sealed for the new device, until it collects it.
    sealed: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    approved_by: Mapped[str | None] = mapped_column(String, nullable=True)
    device_kind: Mapped[str] = mapped_column(String(24), default="app")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))


class AccountPlan(Base):
    """An account's plan (ADR-018). Created on first use: a trial for new
    accounts, a year of Super Premium for accounts made before plans
    launched. Every change is written to the audit log."""

    __tablename__ = "account_plans"

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True)
    # free | base | premium | super_premium
    plan: Mapped[str] = mapped_column(String(16))
    # trial | active | grace | ended. "grace": the plan ended and records or
    # files are outside Free (ADR-018 phase 3).
    state: Mapped[str] = mapped_column(String(16))
    # trial | play | apple | granted
    source: Mapped[str] = mapped_column(String(16))
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # When the plan ends; None for Free, which never ends.
    ends_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    # ADR-018 phase 3: while set, records and files outside the plan are
    # view-only and are deleted on this date unless the plan grows back.
    # Set on any shrink (end or downgrade) that leaves something outside.
    grace_ends_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    # The plan before it shrank ("trial" for a trial), for the app's banner.
    grace_from_plan: Mapped[str | None] = mapped_column(String(16), nullable=True)


class PlanKeepChoice(Base):
    """A record or file the family owner chose to keep during a plan's grace
    period (ADR-018 phase 3). Ids only, never content. Ids that no longer
    exist are ignored, so this table has no foreign keys to records or files."""

    __tablename__ = "plan_keep_choices"
    __table_args__ = (UniqueConstraint("owner_user_id", "kind", "target_id"),)

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    owner_user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    kind: Mapped[str] = mapped_column(String(8))  # record | file
    target_id: Mapped[str] = mapped_column(String)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class PlayPurchase(Base):
    """A Google Play subscription bought for an account (ADR-018 phase 2).

    The purchase token itself is never stored, only its SHA-256, so the
    table can't be used to look up or act on someone's purchase.
    """

    __tablename__ = "play_purchases"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    product_id: Mapped[str] = mapped_column(String(64))
    # Google's subscription state, e.g. SUBSCRIPTION_STATE_ACTIVE; "replaced"
    # when an upgrade or downgrade replaced it.
    state: Mapped[str] = mapped_column(String(48))
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    auto_renewing: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)


class ApplePurchase(Base):
    """An App Store subscription for an account (ADR-018 phase 5): the
    buyer's own, or a share through Apple Family Sharing.

    Apple's transaction ids are never stored, only a SHA-256 of them
    (``key_hash``), so a share or purchase is tied to one account and can't
    move to another.
    """

    __tablename__ = "apple_purchases"

    id: Mapped[str] = mapped_column(String, primary_key=True, default=_uuid)
    key_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    # The product the subscription is on now (it changes on an upgrade).
    product_id: Mapped[str] = mapped_column(String(64))
    # Apple's status: ACTIVE | BILLING_GRACE_PERIOD | BILLING_RETRY |
    # EXPIRED | REVOKED.
    state: Mapped[str] = mapped_column(String(32))
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)
    auto_renewing: Mapped[bool] = mapped_column(Boolean, default=True)
    # True: refunded or withdrawn (a family share that stopped).
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)
    # True: shared with this account through Apple Family Sharing.
    family_shared: Mapped[bool] = mapped_column(Boolean, default=False)
    # Production | Sandbox
    environment: Mapped[str] = mapped_column(String(16))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
    updated_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=_now)
