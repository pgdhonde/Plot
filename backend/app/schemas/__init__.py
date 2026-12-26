"""Pydantic request/response schemas."""
from __future__ import annotations

import datetime as dt
from datetime import date
from typing import Annotated, Literal

from pydantic import BaseModel, EmailStr, Field, SecretStr


# =============================================================================
# Auth
# =============================================================================

class RegisterIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=8)
    display_name: str = ""


DeviceKind = Literal["app", "browser", "browser-temporary"]


class LoginIn(BaseModel):
    email: EmailStr
    password: str
    totp: str | None = None
    # "web": the sign-in ends after 12 hours, whatever happens (ADR-008).
    client: Literal["app", "web"] = "app"
    # This device's ID, if it has keys (ADR-007): ties the tokens to it.
    device_id: str | None = Field(default=None, max_length=64)


class TokenOut(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"  # noqa: S105 - OAuth token type, not a secret
    mfa_required: bool = False


class RefreshIn(BaseModel):
    refresh_token: str


# =============================================================================
# Signup Verification
# =============================================================================

class SignupStartIn(BaseModel):
    """
    Start a new signup verification flow.

    The backend will:
    - normalize/store email
    - normalize/store mobile (only while SMS is on; ignored when off)
    - hash the password
    - generate email OTP
    - generate mobile OTP (only while SMS is on)
    """

    email: EmailStr

    mobile: str | None = Field(
        default=None,
        min_length=8,
        max_length=20,
    )

    password: str = Field(
        min_length=8,
    )

    display_name: str = ""


class SignupStartOut(BaseModel):
    """
    Returned after creating a pending signup.
    """

    signup_id: str

    email: str
    # None: no mobile step (SMS is off).
    mobile: str | None = None

    email_verified: bool = False
    mobile_verified: bool = False


class SignupVerifyOtpIn(BaseModel):
    """
    Used for both email OTP verification
    and mobile OTP verification.
    """

    signup_id: str

    otp: str = Field(
        min_length=6,
        max_length=6,
        pattern=r"^\d{6}$",
    )


class SignupVerifyOut(BaseModel):
    """
    Current verification state after an OTP is verified.
    """

    signup_id: str

    email_verified: bool
    mobile_verified: bool


class ConsentIn(BaseModel):
    """One consent choice (ADR-015). Older builds send only purpose,
    notice_version and action ("grant"/"decline")."""

    purpose: str = Field(max_length=40)

    notice_version: str = Field(default="", max_length=40)

    action: str = Field(default="granted", max_length=16)

    # SHA-256 (hex) of the exact notice text shown.
    notice_hash: str | None = Field(default=None, max_length=64)

    affirmative_action: str = Field(default="not_recorded", max_length=32)


class SignupCompleteIn(BaseModel):
    """
    Complete signup only after both email and mobile
    have been verified.
    """

    signup_id: str

    # ADR-015: the consents chosen before signup, saved with the account in
    # one transaction ("save first, then let the user in"). Older builds
    # send none and record them afterwards via POST /consent.
    consents: list[ConsentIn] | None = Field(default=None, max_length=10)


# =============================================================================
# Keys - Legacy / Compatibility
# =============================================================================

class KeyRegisterIn(BaseModel):
    """
    Legacy compatibility key registration.

    Server stores:
    - public key
    - wrapped private key
    - KDF metadata

    Server never receives the plaintext private key.
    """

    public_key: str
    version: int = 1

    kdf_salt: str

    wrapped_private_key: str

    alg: str = "X25519+AES-256-GCM"
    kdf: str = "argon2id"


class PublicKeyOut(BaseModel):
    user_id: str
    version: int
    public_key: str
    alg: str


# =============================================================================
# Zero-Knowledge Crypto V2
# =============================================================================

class CryptoSetupIn(BaseModel):
    """
    Initial zero-knowledge crypto setup.

    Everything supplied here has already been encrypted
    or wrapped on the client device.

    The backend never receives:
    - User Root Key
    - Recovery Key
    - plaintext account private key
    - plaintext device private key
    """

    account_public_key: str

    encrypted_account_private_key: str
    private_key_nonce: str

    device_name: str
    device_public_key: str

    device_wrapped_urk: str
    device_wrapped_urk_nonce: str

    recovery_wrapped_urk: str
    recovery_nonce: str

    crypto_version: int = 2

    # Made on the phone, so it can sign the device list naming it (ADR-007).
    device_id: Annotated[str, Field(pattern=r"^[0-9a-f]{32}$")] | None = None


class CryptoSetupOut(BaseModel):
    status: str
    device_id: str
    crypto_version: int
    # New sign-in tokens tied to the new device (ADR-007).
    access_token: str = ""
    refresh_token: str = ""


class CryptoProfileOut(BaseModel):
    account_public_key: str

    encrypted_account_private_key: str
    private_key_nonce: str

    crypto_version: int

    key_alg: str
    private_key_wrap_alg: str

    # ADR-007: the signing key; empty until the account has one.
    signing_public_key: str = ""
    encrypted_signing_private_key: str = ""
    signing_private_key_nonce: str = ""


class SigningKeyIn(BaseModel):
    public_key: str = Field(min_length=40, max_length=64)
    encrypted_private_key: str = Field(min_length=40, max_length=128)
    nonce: str = Field(min_length=12, max_length=32)


class SignedDeviceListIO(BaseModel):
    version: int = 0
    payload: str = Field(default="", max_length=16 * 1024)
    signature: str = Field(default="", max_length=128)


class RecoveryPackageOut(BaseModel):
    wrapped_urk: str
    nonce: str
    version: int
    wrap_alg: str


# =============================================================================
# Devices
# =============================================================================

class DeviceOut(BaseModel):
    id: str
    device_name: str
    device_public_key: str
    status: str
    kind: str = "app"
    created_at: dt.datetime | None = None
    last_seen_at: dt.datetime | None = None
    this_device: bool = False


class DeviceRemoveIn(BaseModel):
    password: str = Field(min_length=1, max_length=256)


class DeviceListOut(BaseModel):
    devices: list[DeviceOut]


class DeviceEnrollIn(BaseModel):
    """
    Register a new trusted device after recovery.

    The client sends only:
    - device public key
    - URK wrapped for the new device
    """

    device_name: str
    device_public_key: str

    wrapped_urk: str
    wrapped_urk_nonce: str

    # Recovery (ADR-006): the backup code used, as its lookup ID, and the
    # recovery token proving the email and SMS codes were entered.
    recovery_token: str | None = Field(default=None, max_length=200)
    lookup_id: LookupId | None = None
    # Made on the phone, so it can sign itself into the device list (ADR-007).
    device_id: Annotated[str, Field(pattern=r"^[0-9a-f]{32}$")] | None = None
    # A browser starts as temporary until the user trusts it (ADR-008).
    device_kind: DeviceKind = "app"


class DeviceEnrollOut(BaseModel):
    device_id: str
    status: str
    # New sign-in tokens tied to this device (ADR-007).
    access_token: str = ""
    refresh_token: str = ""


# =============================================================================
# Families
# =============================================================================

class FamilyIn(BaseModel):
    name_meta: str
    region: str = "IN"


class FamilyOut(BaseModel):
    id: str
    name_meta: str
    region: str
    role: str


class MemberIn(BaseModel):
    user_email: EmailStr
    role: str = "member"


# =============================================================================
# Records
# =============================================================================

class EncField(BaseModel):
    field_key: str

    ciphertext: str
    nonce: str

    wrapped_dek: str

    key_version: int = 1


# An ID made on the phone, so it can bind encrypted values to their record,
# file or task before upload (ADR-005 F2). Same form as server IDs.
ClientId = Annotated[str, Field(pattern=r"^[0-9a-f]{32}$")]


class RecordIn(BaseModel):
    id: ClientId | None = None
    family_id: str

    category: str

    subtype_meta: str = ""
    title_meta: str = ""

    fields: list[EncField] = []


class RecordFieldOut(BaseModel):
    field_key: str

    ciphertext: str
    nonce: str

    wrapped_dek: str | None

    key_version: int


class RecordOut(BaseModel):
    id: str
    family_id: str

    category: str

    subtype_meta: str
    title_meta: str

    owner_user_id: str

    # Display name of the owner, set only on records shared by someone else.
    owner_name: str = ""
    # The owner's account key (ADR-005 F2): readers check values were
    # written by it.
    owner_public_key: str = ""

    fields: list[RecordFieldOut] = []
    # Outside the family owner's plan (ADR-018): it can be opened, downloaded
    # and deleted, not changed. Deleted when the grace period ends.
    view_only: bool = False


class LinkIn(BaseModel):
    to_record: str
    relationship: str


class LinkOut(BaseModel):
    id: str
    from_record: str
    to_record: str
    relationship: str


# =============================================================================
# Activities
# =============================================================================

ACTIVITY_KINDS = ("Task", "Reminder", "Alert", "Risk")
ACTIVITY_PRIORITIES = ("Low", "Medium", "High")
ACTIVITY_STATUSES = ("Open", "Done")


class ActivityIn(BaseModel):
    """A task/reminder/alert/risk on a record.

    The title and notes are sealed on the device (`content`); the server only
    sees what it needs to sort and remind: kind, priority, due date, status.
    """

    id: ClientId | None = None
    kind: Literal["Task", "Reminder", "Alert", "Risk"] = "Task"
    priority: Literal["Low", "Medium", "High"] = "Medium"
    due: date | None = None
    status: Literal["Open", "Done"] = "Open"
    content: Sealed

    # A step of the record's family instruction (ADR-001).
    instruction_id: str | None = None
    step_order: int = Field(default=0, ge=0, le=999)
    # Category ids to review before this step can be completed.
    requires: list[CategoryId] = Field(default=[], max_length=10)
    helper_contact_id: str | None = None


# Stages of a task's workflow (ADR-001). "done" is the old "Done".
Stage = Literal["planned", "assigned", "doing", "waiting", "evidence", "review", "done"]
CategoryId = Annotated[str, Field(min_length=1, max_length=40, pattern=r"^[a-z_]+$")]


class MultiSealed(BaseModel):
    """An envelope whose DEK is wrapped for several people (user id -> DEK)."""

    ciphertext: str = Field(min_length=1)
    nonce: str = Field(min_length=1, max_length=64)
    wraps: dict[str, str] = Field(min_length=1, max_length=4)


class ActivityUpdate(BaseModel):
    priority: Literal["Low", "Medium", "High"] | None = None
    due: date | None = None
    clear_due: bool = False
    status: Literal["Open", "Done"] | None = None
    content: Sealed | None = None
    # When the task is assigned, the new content's DEK wrapped for the
    # assignee too (user id -> DEK).
    content_wraps: dict[str, str] = Field(default={}, max_length=2)

    stage: Stage | None = None
    requires: list[CategoryId] | None = Field(default=None, max_length=10)
    reviewed: list[CategoryId] | None = Field(default=None, max_length=10)
    helper_contact_id: str | None = None
    clear_helper: bool = False
    step_order: int | None = Field(default=None, ge=0, le=999)
    evidence: MultiSealed | None = None


class ActivityOut(BaseModel):
    id: str
    record_id: str
    kind: str
    priority: str
    due: str | None
    status: str
    # Null when this user has no key for it (e.g. created by another member).
    content: Sealed | None
    created_at: str

    instruction_id: str | None = None
    step_order: int = 0
    stage: str = "planned"
    assignee_user_id: str | None = None
    assignee_name: str = ""
    assignee_email: str = ""
    helper_contact_id: str | None = None
    requires: list[str] = []
    reviewed: list[str] = []
    evidence: Sealed | None = None
    approved_by: str | None = None
    approved_at: str | None = None
    # Public keys (not secret) so a device can make evidence readable by both.
    owner_user_id: str = ""
    owner_public_key: str = ""
    assignee_public_key: str = ""
    # False on tasks assigned to me on someone else's record.
    mine: bool = True
    record_title: str = ""
    record_category: str = ""
    owner_name: str = ""


class AssigneeLookupIn(BaseModel):
    email: EmailStr


class AssigneeOut(BaseModel):
    user_id: str
    email: str
    name: str
    public_key: str


class AssignIn(BaseModel):
    """Assign (email) or unassign (null). The task's content DEK — and the
    evidence DEK, if there is evidence — re-wrapped to the assignee's public
    key on the owner's device."""

    email: EmailStr | None = None
    content_wrapped_dek: str | None = Field(default=None, max_length=512)
    evidence_wrapped_dek: str | None = Field(default=None, max_length=512)


class InstructionIn(BaseModel):
    content: Sealed
    review_on: date | None = None


class InstructionOut(BaseModel):
    id: str
    record_id: str
    content: Sealed | None
    review_on: str | None
    created_at: str
    updated_at: str


class CheckinIn(BaseModel):
    day: date
    category_id: str = Field(default="", max_length=40)
    answer: Literal["covered", "check"]
    activity_id: str | None = None


class CheckinOut(BaseModel):
    id: str
    day: str
    category_id: str
    answer: str
    activity_id: str | None


# =============================================================================
# Continuity
# =============================================================================

class ContinuityIn(BaseModel):
    trigger: str

    ciphertext: str
    nonce: str

    wrapped_dek: str

    helper_meta: str = ""


# =============================================================================
# Sharing
# =============================================================================

class AttachmentWrapIn(BaseModel):
    """A file's name and content DEKs wrapped to one recipient (ADR-013)."""

    name_wrapped_dek: str = Field(min_length=1, max_length=512)
    content_wrapped_dek: str = Field(min_length=1, max_length=512)


class ShareIn(BaseModel):
    record_id: str

    # Who to share with: their Tijori account email (preferred) or user id.
    recipient_email: EmailStr | None = None
    recipient_user_id: str | None = None

    field_scope: list[str] = Field(default=[], max_length=100)

    # field_key -> DEK re-wrapped to the recipient's public key on the
    # sharer's device. The server never sees a plaintext DEK.
    recipient_wrapped_deks: dict[str, str] = {}

    expires_at: str | None = None

    # Why it is shared, from a fixed list (ADR-001).
    purpose: SharePurpose = ""

    # The share notice the app showed (ADR-015), e.g. "share-review-1.1";
    # recorded with the consent. Older apps send none (share-review-1.0).
    notice_version: str | None = Field(default=None, max_length=40)

    # Attached files to share (ADR-013), with their name and content DEKs
    # re-wrapped to the recipient on the sharer's device. Files left out
    # stop being shared. None keeps an existing share's files as they are
    # (a new share then has none).
    attachment_scope: list[str] | None = Field(default=None, max_length=200)
    recipient_attachment_wraps: dict[str, AttachmentWrapIn] = {}


class AttachmentShareWrapIn(AttachmentWrapIn):
    """A new file's DEKs re-wrapped for one existing share (ADR-013 2b)."""

    grant_id: str


class AttachmentShareWrapsIn(BaseModel):
    wraps: list[AttachmentShareWrapIn] = Field(default=[], max_length=100)


class RecipientLookupIn(BaseModel):
    email: EmailStr


class RecipientOut(BaseModel):
    user_id: str
    email: str
    public_key: str


class ShareOut(BaseModel):
    id: str

    recipient_email: str = ""

    record_id: str

    recipient_user_id: str

    field_scope: list[str]

    status: str

    expires_at: str | None

    purpose: str = ""

    attachment_scope: list[str] = []

    # So the sharer's device can wrap files added later (ADR-013 2b); it
    # still pins and checks the key before using it.
    recipient_public_key: str = ""


SharePurpose = Literal[
    "", "legal_help", "tax_filing", "insurance_claim", "property_sale",
    "emergency", "family_info", "other",
]


# =============================================================================
# Emergency Access
# =============================================================================

class EmergencyRuleIn(BaseModel):
    record_id: str

    recipient_user_id: str

    verification: str = "time-delay"

    delay_hours: int = 24

    field_scope: list[str] = []


class EmergencyRequestIn(BaseModel):
    rule_id: str


# =============================================================================
# Flows
# =============================================================================

class FlowIn(BaseModel):
    record_id: str
    variant: str = Field(min_length=1, max_length=80)
    scenario: str = Field(default="", max_length=80)


class FlowStepIn(BaseModel):
    """Progress on one step. What happened, evidence and who handled it are
    sealed on the device in `content`; the server sees only status/date."""

    step: int
    status: Literal["InProgress", "Completed"] = "Completed"
    date: dt.date | None = None
    reviewed: bool = False
    content: Sealed | None = None


class AuthorityIn(BaseModel):
    """Who confirmed authority to act is sealed in `content`."""

    authority: bool
    content: Sealed | None = None


# =============================================================================
# Consent
# =============================================================================



# =============================================================================
# AI Gateway
# =============================================================================

class AIRequestIn(BaseModel):
    purpose: str

    classification: str

    needs_protected_plaintext: bool = False

# =============================================================================
# Partner deliveries / inbox
# =============================================================================

class SealedField(BaseModel):
    """A field sealed by the vendor to the recipient's account public key.

    Same envelope as EncField, but with hard size limits because the sender is
    a third party.
    """

    field_key: str = Field(min_length=1, max_length=80)
    ciphertext: str = Field(min_length=1, max_length=64 * 1024)
    nonce: str = Field(min_length=1, max_length=64)
    wrapped_dek: str = Field(min_length=1, max_length=512)
    key_version: int = Field(default=1, ge=1, le=100)


class DeliveryIn(BaseModel):
    # Chosen by the partner (32 hex characters) so envelope v2 can bind each
    # value to this delivery before it is sent (ADR-017). Optional for v1.
    id: ClientId | None = None
    tijori_id: str = Field(min_length=6, max_length=32)
    # Fixed codes from GET /partner/categories (ADR-021), e.g. "0019" and
    # "0019-00001". The server stores the app's own category and sub-type.
    category_code: str = Field(pattern=r"^\d{4}$")
    subtype_code: str = Field(pattern=r"^\d{4}-\d{5}$")
    # Shown in the inbox before the user decrypts; must not contain secrets.
    title_meta: str = Field(default="", max_length=120)
    fields: list[SealedField] = Field(default=[])
    # Files sent afterwards, one per request (ADR-017). The customer sees the
    # delivery only once all of them have arrived.
    files_expected: int = Field(default=0, ge=0, le=50)
    # ADR-017 slice 2. The staff member who sent it, as the firm names them.
    # Readable by Tijori: a staff name only, never customer data.
    sent_by: str = Field(default="", max_length=100)
    # Who it is for (e.g. a family member's name), sealed to the customer
    # exactly like a field with the key "__for_person". Needs envelope v2.
    for_person: "SealedPerson | None" = None


class SealedPerson(BaseModel):
    ciphertext: str = Field(min_length=1, max_length=4 * 1024)
    nonce: str = Field(min_length=1, max_length=64)
    wrapped_dek: str = Field(min_length=1, max_length=512)
    key_version: int = Field(default=2, ge=2, le=2)


class DeliveryReceipt(BaseModel):
    id: str
    status: str
    files_expected: int = 0
    files_received: int = 0


class DeliveryFileIn(BaseModel):
    """One file of a delivery, sealed by the partner to the customer's key:
    name and content separately, each with its own DEK (ADR-017)."""

    id: ClientId | None = None
    kind: str = Field(default="document", max_length=32)
    mime_type: str = Field(max_length=100)
    size_bytes: int = Field(ge=0)
    name: "Sealed"
    content: "Sealed"


class DeliveryStreamFileIn(BaseModel):
    """Start sending a delivery file in chunks (ADR-023 Addendum B). The
    chunks follow as raw bytes; the file counts as received only when all
    have arrived. content_wrapped_dek is the file key sealed to the
    customer (envelope v2, context dlv:<delivery>|file:<file>|content)."""

    id: ClientId
    kind: str = Field(default="document", max_length=32)
    mime_type: str = Field(max_length=100)
    size_bytes: int = Field(ge=0)
    name: "Sealed"
    content_wrapped_dek: str = Field(min_length=1, max_length=512)
    stream_header: str = Field(min_length=1, max_length=128)
    chunk_size: int


class DeliveryStreamFileOut(BaseModel):
    file_id: str
    chunk_size: int
    chunk_count: int
    # Chunk numbers already received (for resuming).
    received: list[int]
    complete: bool
    # When an unfinished upload is dropped.
    expires_at: str


class DeliveryFileOut(BaseModel):
    id: str
    kind: str
    mime_type: str
    size_bytes: int
    name: "Sealed"
    # ADR-023 Addendum B. "stream-v1": fetch the chunks from
    # /inbox/{id}/files/{file id}/chunks/{n}; content_wrapped_dek opens the
    # file key and stream_header is the base64 header.
    content_format: str = "whole-v1"
    chunk_size: int = 0
    chunk_count: int = 0
    stream_header: str = ""
    content_wrapped_dek: str = ""


class DeliveryFileContentOut(BaseModel):
    id: str
    # None for a "stream-v1" file (its content is in chunks).
    content: "Sealed | None"
    content_format: str = "whole-v1"
    chunk_size: int = 0
    chunk_count: int = 0
    stream_header: str = ""
    content_wrapped_dek: str = ""


class PartnerConnectIn(BaseModel):
    tijori_id: str = Field(min_length=6, max_length=32)


class PartnerConnectOut(BaseModel):
    status: str


class PartnerConnectionOut(BaseModel):
    """A partner as the customer sees it in Partners → Connections."""

    id: str
    partner_id: str
    partner_name: str
    partner_kind: str
    categories: list[str]
    status: str
    requested_at: str
    decided_at: str | None = None
    # ADR-017 slice 2: the firm's directory entry ("Details given by the firm").
    contacts: dict[str, str] = {}
    # ADR-017 slice 4: the portal a firm comes through ("through [portal]",
    # details checked by the portal, not by Tijori); "" for a direct partner.
    via: str = ""
    # The firm's name before its last change, and when it changed.
    previous_name: str = ""
    renamed_at: str | None = None


class PartnerConnectionDecisionIn(BaseModel):
    """The notice the customer saw (ADR-015): version and the fingerprint of
    its exact text."""

    notice_version: str = Field(max_length=40)
    notice_hash: str | None = Field(default=None, max_length=64)


class RecipientKeyOut(BaseModel):
    tijori_id: str
    public_key: str
    key_version: int


class InboxItemOut(BaseModel):
    id: str
    partner_name: str
    partner_kind: str
    category: str
    subtype_meta: str
    title_meta: str
    status: str
    created_at: str
    expires_at: str
    fields: list[SealedField] = []
    # ADR-017
    partner_id: str = ""
    partner_categories: list[str] = []
    connected: bool = False
    files: list[DeliveryFileOut] = []
    # ADR-017 slice 2
    sent_by: str = ""
    for_person: SealedPerson | None = None


class DeliveryHistoryOut(BaseModel):
    """A decided delivery in Received documents → History. Metadata only:
    the content was erased when it was decided."""

    id: str
    partner_name: str
    partner_kind: str
    category: str
    title_meta: str
    sent_by: str
    files: int
    # accepted | rejected | expired | withdrawn
    status: str
    created_at: str
    decided_at: str | None = None


class PartnerReportIn(BaseModel):
    reason: Literal["spam", "impersonation", "wrong_request", "other"]
    note: str = Field(default="", max_length=1000)
    # Block the firm in the same step.
    block: bool = False
    # The notice shown with Block (needed when block is true).
    notice_version: str | None = Field(default=None, max_length=40)
    notice_hash: str | None = Field(default=None, max_length=64)


class SupportThreadIn(BaseModel):
    kind: Literal["general", "privacy", "grievance", "partner"]
    subject: str = Field(min_length=1, max_length=120)
    body: str = Field(min_length=1, max_length=5000)
    partner_id: str | None = Field(default=None, max_length=64)


class SupportMessageIn(BaseModel):
    body: str = Field(min_length=1, max_length=5000)


class SupportMessageOut(BaseModel):
    sender: str
    body: str
    created_at: str


class SupportThreadOut(BaseModel):
    id: str
    reference: str
    kind: str
    subject: str
    partner_id: str | None = None
    partner_name: str | None = None
    status: str
    created_at: str
    updated_at: str
    messages: list[SupportMessageOut] = []


class RightsRequestIn(BaseModel):
    right: Literal["access", "correction", "erasure", "nomination"]
    details: str = Field(min_length=1, max_length=5000)


class RightsRequestOut(BaseModel):
    id: str
    reference: str
    right: str
    details: str
    status: str
    response: str
    created_at: str
    updated_at: str


class InboxAcceptIn(BaseModel):
    family_id: str
    # Set by apps that re-seal the delivery on the phone (ADR-005 F2): the
    # record they created from it. The vendor's ciphertext is then not copied.
    record_id: str | None = None


class TijoriIdOut(BaseModel):
    # Permanent once created (ADR-022); None only before encryption is set up.
    tijori_id: str | None
    # Partner requests paused: partners can't connect, fetch the key or send.
    paused: bool = False


class TijoriIdPauseIn(BaseModel):
    paused: bool


# =============================================================================
# Attachments + field updates
# =============================================================================

ATTACHMENT_KINDS = {"document", "bill", "photo", "receipt", "audio"}


class Sealed(BaseModel):
    """One AES-256-GCM envelope (same shape as a record field, minus the key)."""

    ciphertext: str = Field(min_length=1)
    nonce: str = Field(min_length=1, max_length=64)
    wrapped_dek: str = Field(min_length=1, max_length=512)


class AttachmentIn(BaseModel):
    id: ClientId | None = None
    kind: str = Field(default="document", max_length=32)
    mime_type: str = Field(default="application/octet-stream", max_length=100)
    size_bytes: int = Field(ge=0)
    name: Sealed
    content: Sealed
    key_version: int = Field(default=1, ge=1, le=100)


class AttachmentOut(BaseModel):
    id: str
    record_id: str
    kind: str
    mime_type: str
    size_bytes: int
    name: Sealed
    key_version: int
    created_at: str
    # The content DEK wrapped to the caller, so the owner's device can share
    # a file without downloading it (ADR-013). The content itself comes from
    # /attachments/{id}/content.
    content_wrapped_dek: str = ""
    # ADR-023: "whole-v1" or "stream-v1". For stream files the chunks come
    # from /attachments/{id}/chunks/{n}; the header (base64) and counts are
    # here. The chunk count is a hint: the app checks the file's end itself.
    content_format: str = "whole-v1"
    chunk_size: int = 0
    chunk_count: int = 0
    stream_header: str = ""


class AttachmentContentOut(BaseModel):
    id: str
    # Empty for stream files (ADR-023): see the fields below.
    content: Sealed | None = None
    key_version: int
    content_format: str = "whole-v1"
    content_wrapped_dek: str = ""
    chunk_size: int = 0
    chunk_count: int = 0
    stream_header: str = ""


class StreamUploadIn(BaseModel):
    """Start uploading a stream file (ADR-023). The chunks follow as raw
    bytes; the file appears on the record only when all have arrived.
    The id is required: the app seals the file to it before uploading."""

    id: ClientId
    kind: str = Field(default="document", max_length=32)
    mime_type: str = Field(default="application/octet-stream", max_length=100)
    size_bytes: int = Field(ge=0)
    name: Sealed
    content_wrapped_dek: str = Field(min_length=1, max_length=512)
    stream_header: str = Field(min_length=1, max_length=128)
    chunk_size: int
    key_version: int = Field(default=2, ge=2, le=100)


class StreamUploadOut(BaseModel):
    upload_id: str
    attachment_id: str
    chunk_size: int
    chunk_count: int
    # Chunk numbers already received (for resuming).
    received: list[int]
    expires_at: str


class FieldsUpsertIn(BaseModel):
    """Add fields to a record, replacing any existing field with the same key,
    and remove the fields named in ``remove_field_keys``."""

    fields: list[EncField] = Field(default=[], max_length=50)
    remove_field_keys: list[str] = Field(default=[], max_length=50)


class RecordUpdateIn(BaseModel):
    """Rename a record or change its type. Omitted values stay as they are."""

    title_meta: str | None = Field(default=None, max_length=120)
    subtype_meta: str | None = Field(default=None, max_length=80)


class SignupResendIn(BaseModel):
    signup_id: str
    channel: Literal["email", "mobile"]


class SignupResendOut(BaseModel):
    signup_id: str
    channel: str
    resend_after_seconds: int


class NotificationPrefsIO(BaseModel):
    email_summary: bool = True


class ContactIn(BaseModel):
    email: EmailStr
    name: str = Field(default="", max_length=80)
    relation: Literal["family", "trusted"]
    relationship: str = Field(default="", max_length=40)


class ContactOut(BaseModel):
    id: str
    email: str
    name: str
    relation: str
    relationship: str
    # "active" = has a Tijori account and can be shared with;
    # "pending" = not on Tijori yet.
    status: str
    # Private details (phone, notes, fee, days) — only for whoever wrote them.
    details: Sealed | None = None
    # For people with a Tijori account (ADR-007 "Confirm it's really …"):
    # their account and account key, which the app compares in person.
    user_id: str = ""
    account_public_key: str = ""
    # Shown to the family's owner for a Family member: records they added to
    # the family, which removing them deletes (ADR-011).
    records_added: int = 0


class ContactDetailsIn(BaseModel):
    details: Sealed | None = None


class PasswordCheckIn(BaseModel):
    """Unlocking the app (ADR-009)."""
    password: str = Field(min_length=1, max_length=256)


class DeleteAccountIn(BaseModel):
    password: str = Field(min_length=1)
    # Must be exactly "DELETE": a deliberate second confirmation.
    confirm: str
    # The Android app's current Google Play purchase tokens, to cancel the
    # subscription first (ADR-018 decision 11). Secret: never logged.
    play_tokens: list[SecretStr] = Field(default_factory=list)
    # "Delete anyway" after cancelling failed.
    skip_play_cancel: bool = False


class PushTokenIn(BaseModel):
    token: str = Field(min_length=10, max_length=4096)
    platform: Literal["android", "ios"] = "android"


# =============================================================================
# Recovery with backup codes (ADR-006)
# =============================================================================

BACKUP_CODE_COUNT = 10

# One-way lookup ID derived on the device from a backup code (hex, 16 bytes).
LookupId = Annotated[str, Field(pattern=r"^[0-9a-f]{32}$")]


class RecoveryCodeIn(BaseModel):
    lookup_id: LookupId
    wrapped_urk: str = Field(min_length=8, max_length=512)  # base64
    nonce: str = Field(min_length=8, max_length=64)  # base64


class RecoveryCodesIn(BaseModel):
    """Replaces the whole set; the password confirms it is really the user."""

    password: str = Field(min_length=1, max_length=256)
    codes: list[RecoveryCodeIn] = Field(
        min_length=BACKUP_CODE_COUNT, max_length=BACKUP_CODE_COUNT
    )


class RecoveryCodesStatusOut(BaseModel):
    total: int
    unused: int
    created_at: dt.datetime | None = None


class RecoveryStartOut(BaseModel):
    recovery_id: str
    email_hint: str
    # None: no SMS code this time (SMS is off, or no mobile on the account).
    mobile_hint: str | None = None


class RecoveryVerifyIn(BaseModel):
    recovery_id: str
    email_otp: str = Field(pattern=r"^\d{6}$")
    mobile_otp: str | None = Field(default=None, pattern=r"^\d{6}$")


class PasswordResetStartIn(BaseModel):
    email: EmailStr


class PasswordResetStartOut(BaseModel):
    # A short-lived signed reset ticket, sent back with the code(s).
    reset_id: str
    # Also ask for an SMS code.
    needs_sms: bool
    resend_after_seconds: int


class PasswordResetCompleteIn(BaseModel):
    reset_id: str = Field(min_length=20, max_length=4096)
    email_code: str = Field(pattern=r"^\d{6}$")
    mobile_code: str | None = Field(default=None, pattern=r"^\d{6}$")
    new_password: str = Field(min_length=8, max_length=200)


class AuthOptionsOut(BaseModel):
    """What the sign-up and recovery screens should ask for."""

    sms_enabled: bool


class RecoveryTokenOut(BaseModel):
    recovery_token: str
    expires_in: int


class RecoveryPackageIn(BaseModel):
    recovery_token: str = Field(min_length=20, max_length=200)
    lookup_id: LookupId


class BackupCodePackageOut(BaseModel):
    """One code's locked URK plus the account key it opens — all ciphertext."""

    wrapped_urk: str
    nonce: str
    account_public_key: str
    encrypted_account_private_key: str
    private_key_nonce: str


# =============================================================================
# Linking a device (ADR-007 Part 3)
# =============================================================================


class LinkStartIn(BaseModel):
    device_id: Annotated[str, Field(pattern=r"^[0-9a-f]{32}$")]
    device_name: str = Field(default="", max_length=80)
    device_public_key: str = Field(min_length=40, max_length=64)
    device_kind: DeviceKind = "app"


class LinkStartOut(BaseModel):
    session_id: str
    code: str
    expires_at: dt.datetime


class LinkLookupOut(BaseModel):
    session_id: str
    device_id: str
    device_name: str
    device_public_key: str


class LinkApproveIn(BaseModel):
    sealed: Sealed


class LinkApproveOut(BaseModel):
    device_id: str


class LinkPollOut(BaseModel):
    status: str
    device_id: str = ""
    sealed: dict | None = None
    access_token: str = ""
    refresh_token: str = ""


# =============================================================================
# ADR-017 slice 3: customer-to-partner sharing and partner requests
# =============================================================================

PartnerPurpose = Literal[
    "itr_filing", "investment_review", "insurance_servicing", "kyc",
    "loan_application", "legal_matter", "other",
]


class SealedSmall(BaseModel):
    """A short sealed value (an item name, a reason, a note)."""

    ciphertext: str = Field(min_length=1, max_length=4 * 1024)
    nonce: str = Field(min_length=1, max_length=64)
    wrapped_dek: str = Field(min_length=1, max_length=512)


class PartnerKeyIn(BaseModel):
    public_key: str = Field(min_length=1, max_length=64)  # base64, 32 bytes


class PartnerKeyOut(BaseModel):
    public_key: str | None
    key_version: int
    status: str  # none | unconfirmed | confirmed


class FirmKeyOut(PartnerKeyOut):
    partner_id: str
    # ADR-023 Addendum A1: the file formats the firm reads. Without
    # "stream-v1" only files of 10 MB or less can be shared with it.
    file_formats: list[str] = ["whole-v1"]


PartnerFileFormat = Literal["whole-v1", "stream-v1"]


class PartnerCapabilitiesIn(BaseModel):
    """ADR-023 Addendum A1: what the firm's software can read."""

    file_formats: list[PartnerFileFormat] = Field(min_length=1, max_length=2)


class PartnerCapabilitiesOut(BaseModel):
    file_formats: list[str]


class StaffKeyOut(BaseModel):
    """A staff member's public key at a firm behind a portal (ADR-017
    slice 4), as Tijori fetched it from the portal."""

    key_id: str
    public_key: str  # base64, 32 bytes (X25519)
    version: int
    first_seen_at: str
    changed_at: str | None = None
    # The key the portal marked as the firm head ("role": "head").
    is_head: bool = False


class StaffKeysOut(BaseModel):
    partner_id: str
    keys: list[StaffKeyOut]
    # For the customer: true when no staff is assigned to them yet and
    # [keys] is the firm head's key alone (ADR-017 slice 4).
    to_head: bool = False
    # ADR-023 Addendum A1, as in FirmKeyOut.
    file_formats: list[str] = ["whole-v1"]


class StaffAssignIn(BaseModel):
    """ADR-017 slice 4: the staff a firm assigns to one customer, by key_id
    only (each one of the firm's fetched keys)."""

    key_ids: list[Annotated[str, Field(pattern=r"^[A-Za-z0-9._-]{1,64}$")]] = Field(
        min_length=1, max_length=5)


class StaffAssignOut(BaseModel):
    tijori_id: str
    key_ids: list[str]


class PartnerRequestItemIn(BaseModel):
    id: str = Field(pattern=r"^[0-9a-z]{1,16}$")
    category_code: str = Field(pattern=r"^\d{4}$")
    subtype_code: str = Field(pattern=r"^\d{4}-\d{5}$")
    name: SealedSmall


class PartnerRequestIn(BaseModel):
    id: ClientId
    tijori_id: str = Field(min_length=1, max_length=32)
    purpose: PartnerPurpose
    items: list[PartnerRequestItemIn] = Field(min_length=1)
    due_date: date
    reason: SealedSmall | None = None
    for_person: SealedSmall | None = None


class PartnerRequestItemOut(BaseModel):
    id: str
    category_code: str
    subtype_code: str
    status: str  # open | shared | declined


class PartnerRequestOut(BaseModel):
    id: str
    tijori_id: str | None
    purpose: str
    due_date: str
    status: str
    items: list[PartnerRequestItemOut]
    created_at: str


class CustomerRequestItemOut(PartnerRequestItemOut):
    category: str
    subtype: str
    name: dict


class CustomerRequestOut(BaseModel):
    id: str
    partner_id: str
    partner_name: str
    partner_kind: str
    purpose: str
    due_date: str
    status: str
    items: list[CustomerRequestItemOut]
    reason: dict | None
    for_person: dict | None
    created_at: str
    # ADR-017 slice 4: the portal the firm comes through; "" if direct.
    via: str = ""


class RequestDeclineIn(BaseModel):
    item_ids: list[str] = Field(default_factory=list)  # empty: the whole request


class StaffWrap(BaseModel):
    """ADR-017 slice 4: the value's key wrapped to one staff key, with
    envelope v2's usual wrap (bound to that staff key and the item)."""

    key_id: str = Field(pattern=r"^[A-Za-z0-9._-]{1,64}$")
    wrapped_dek: str = Field(min_length=1, max_length=512)


class StaffKeyRef(BaseModel):
    """A staff key the phone sealed a share to, as it remembered it."""

    key_id: str = Field(pattern=r"^[A-Za-z0-9._-]{1,64}$")
    public_key: str = Field(min_length=1, max_length=64)


class ShareSealed(BaseModel):
    """A value sealed for a share: to the firm key (wrapped_dek), or for a
    firm behind a portal to each staff key (wraps, wrapped_dek empty)."""

    ciphertext: str = Field(min_length=1)
    nonce: str = Field(min_length=1, max_length=64)
    wrapped_dek: str = Field(default="", max_length=512)
    wraps: list[StaffWrap] = Field(default_factory=list, max_length=20)


class ShareSealedSmall(ShareSealed):
    ciphertext: str = Field(min_length=1, max_length=4 * 1024)


class ShareFieldIn(ShareSealed):
    field_key: str = Field(min_length=1, max_length=80)
    ciphertext: str = Field(min_length=1, max_length=64 * 1024)


class PartnerShareIn(BaseModel):
    id: ClientId
    partner_id: str = Field(min_length=1, max_length=64)
    # The firm key the phone encrypted to (pinned); refused if it changed.
    # Not used for a firm behind a portal (ADR-017 slice 4).
    firm_public_key: str = Field(default="", max_length=64)
    firm_key_version: int = Field(default=0, ge=0)
    # ADR-017 slice 4: the staff keys the phone sealed to, for a firm behind
    # a portal; refused unless they are exactly the firm's current keys.
    staff_keys: list[StaffKeyRef] = Field(default_factory=list, max_length=20)
    category: str = Field(min_length=1, max_length=64)
    purpose: PartnerPurpose
    access_days: Literal[7, 30, 90] = 30
    request_id: ClientId | None = None
    request_item_ids: list[str] = Field(default_factory=list)
    fields: list[ShareFieldIn] = Field(default_factory=list)
    files_expected: int = Field(default=0, ge=0)
    note: ShareSealedSmall | None = None
    notice_version: str = Field(min_length=1, max_length=32)
    notice_hash: str | None = Field(default=None, max_length=64)


class ShareFileIn(BaseModel):
    id: ClientId
    kind: str = Field(default="document", max_length=32)
    mime_type: str = Field(max_length=100)
    size_bytes: int = Field(ge=0)
    name: ShareSealed
    content: ShareSealed


class ShareKeyIn(BaseModel):
    """The key of a chunked share file: wrapped to the firm key
    (wrapped_dek), or for a firm behind a portal to each staff key (wraps)."""

    wrapped_dek: str = Field(default="", max_length=512)
    wraps: list[StaffWrap] = Field(default_factory=list, max_length=20)


class ShareStreamFileIn(BaseModel):
    """Start sending a share file in chunks (ADR-023 Addendum A2). The
    chunks follow as raw bytes; the file counts as received only when all
    have arrived."""

    id: ClientId
    kind: str = Field(default="document", max_length=32)
    mime_type: str = Field(max_length=100)
    size_bytes: int = Field(ge=0)
    name: ShareSealed
    content_key: ShareKeyIn
    stream_header: str = Field(min_length=1, max_length=128)
    chunk_size: int


class ShareStreamFileOut(BaseModel):
    file_id: str
    chunk_size: int
    chunk_count: int
    # Chunk numbers already received (for resuming).
    received: list[int]
    complete: bool


class ShareRevokeIn(BaseModel):
    notice_version: str = Field(min_length=1, max_length=32)
    notice_hash: str | None = Field(default=None, max_length=64)


class AccessLogOut(BaseModel):
    action: str
    file_id: str | None
    at: str


class CustomerShareOut(BaseModel):
    id: str
    partner_id: str
    partner_name: str
    category: str
    purpose: str
    access_days: int
    request_id: str | None
    field_count: int
    files_expected: int
    files_received: int
    status: str
    created_at: str
    expires_at: str
    ended_at: str | None
    access_log: list[AccessLogOut]


class PartnerShareSummaryOut(BaseModel):
    id: str
    tijori_id: str | None
    request_id: str | None
    category_code: str | None
    purpose: str
    field_count: int
    file_count: int
    status: str
    created_at: str
    expires_at: str


class PartnerShareFileOut(BaseModel):
    id: str
    kind: str
    mime_type: str
    size_bytes: int
    name: dict
    # ADR-023 Addendum A2. "stream-v1": fetch the chunks from
    # /partner/shares/{id}/files/{file id}/chunks/{n}; content_key is
    # {wrapped_dek} or {wraps}, and stream_header is the base64 header.
    content_format: str = "whole-v1"
    chunk_size: int = 0
    chunk_count: int = 0
    stream_header: str = ""
    content_key: dict | None = None


class PartnerShareOut(PartnerShareSummaryOut):
    customer_public_key: str
    customer_key_version: int
    firm_key_version: int
    # ADR-017 slice 4: the staff keys the share was sealed to ([{key_id,
    # public_key}]); each sealed value then has "wraps", one per key.
    staff_keys: list[dict] = []
    fields: list[dict]
    files: list[PartnerShareFileOut]
    note: dict | None


class PartnerShareFileContentOut(BaseModel):
    id: str
    # None for a "stream-v1" file (its content is in chunks).
    content: dict | None
    content_format: str = "whole-v1"
    chunk_size: int = 0
    chunk_count: int = 0
    stream_header: str = ""
    content_key: dict | None = None
