"""Pydantic request/response schemas."""
from __future__ import annotations

import datetime as dt
from datetime import date
from typing import Literal

from pydantic import BaseModel, EmailStr, Field


# =============================================================================
# Auth
# =============================================================================

class RegisterIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=8)
    display_name: str = ""


class LoginIn(BaseModel):
    email: EmailStr
    password: str
    totp: str | None = None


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
    - normalize/store mobile
    - hash the password
    - generate email OTP
    - generate mobile OTP
    """

    email: EmailStr

    mobile: str = Field(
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
    mobile: str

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


class SignupCompleteIn(BaseModel):
    """
    Complete signup only after both email and mobile
    have been verified.
    """

    signup_id: str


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


class CryptoSetupOut(BaseModel):
    status: str
    device_id: str
    crypto_version: int


class CryptoProfileOut(BaseModel):
    account_public_key: str

    encrypted_account_private_key: str
    private_key_nonce: str

    crypto_version: int

    key_alg: str
    private_key_wrap_alg: str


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


class DeviceEnrollOut(BaseModel):
    device_id: str
    status: str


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


class RecordIn(BaseModel):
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

    fields: list[RecordFieldOut] = []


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

    kind: Literal["Task", "Reminder", "Alert", "Risk"] = "Task"
    priority: Literal["Low", "Medium", "High"] = "Medium"
    due: date | None = None
    status: Literal["Open", "Done"] = "Open"
    content: Sealed


class ActivityUpdate(BaseModel):
    priority: Literal["Low", "Medium", "High"] | None = None
    due: date | None = None
    clear_due: bool = False
    status: Literal["Open", "Done"] | None = None
    content: Sealed | None = None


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

class ConsentIn(BaseModel):
    purpose: str

    notice_version: str = "1.0"

    action: str = "grant"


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
    tijori_id: str = Field(min_length=6, max_length=32)
    category: str = Field(min_length=1, max_length=40)
    subtype_meta: str = Field(default="", max_length=80)
    # Shown in the inbox before the user decrypts; must not contain secrets.
    title_meta: str = Field(default="", max_length=120)
    fields: list[SealedField] = Field(min_length=1)


class DeliveryReceipt(BaseModel):
    id: str
    status: str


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


class InboxAcceptIn(BaseModel):
    family_id: str


class TijoriIdOut(BaseModel):
    tijori_id: str | None


# =============================================================================
# Attachments + field updates
# =============================================================================

ATTACHMENT_KINDS = {"document", "bill", "photo", "receipt"}


class Sealed(BaseModel):
    """One AES-256-GCM envelope (same shape as a record field, minus the key)."""

    ciphertext: str = Field(min_length=1)
    nonce: str = Field(min_length=1, max_length=64)
    wrapped_dek: str = Field(min_length=1, max_length=512)


class AttachmentIn(BaseModel):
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


class AttachmentContentOut(BaseModel):
    id: str
    content: Sealed
    key_version: int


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


class DeleteAccountIn(BaseModel):
    password: str = Field(min_length=1)
    # Must be exactly "DELETE": a deliberate second confirmation.
    confirm: str


class PushTokenIn(BaseModel):
    token: str = Field(min_length=10, max_length=4096)
    platform: Literal["android", "ios"] = "android"
