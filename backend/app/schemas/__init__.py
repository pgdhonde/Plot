"""Pydantic request/response schemas."""
from __future__ import annotations

from pydantic import BaseModel, EmailStr, Field


# ---- Auth ----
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
    token_type: str = "bearer"
    mfa_required: bool = False


class RefreshIn(BaseModel):
    refresh_token: str


# ---- Keys (zero-knowledge) ----
class KeyRegisterIn(BaseModel):
    public_key: str  # base64; server stores verbatim
    version: int = 1
    kdf_salt: str  # base64
    wrapped_private_key: str  # base64; opaque to server
    alg: str = "ECC-P256+AES-256-GCM"
    kdf: str = "argon2id"


class PublicKeyOut(BaseModel):
    user_id: str
    version: int
    public_key: str
    alg: str


# ---- Families ----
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


# ---- Records ----
class EncField(BaseModel):
    field_key: str
    ciphertext: str  # base64
    nonce: str  # base64
    wrapped_dek: str  # base64 (wrapped to owner key)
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
    fields: list[RecordFieldOut] = []


class LinkIn(BaseModel):
    to_record: str
    topic: str = ""


class ActivityIn(BaseModel):
    kind: str
    priority: str = "Medium"
    due: str | None = None
    assignee_meta: str = ""
    status: str = "Open"
    title_meta: str = ""
    ciphertext: str | None = None
    nonce: str | None = None
    wrapped_dek: str | None = None


class ContinuityIn(BaseModel):
    trigger: str
    ciphertext: str
    nonce: str
    wrapped_dek: str
    helper_meta: str = ""


# ---- Sharing ----
class ShareIn(BaseModel):
    record_id: str
    recipient_user_id: str
    field_scope: list[str] = []
    # recipient-wrapped DEKs: field_key -> wrapped_dek (base64), produced on device
    recipient_wrapped_deks: dict[str, str] = {}
    expires_at: str | None = None


class ShareOut(BaseModel):
    id: str
    record_id: str
    recipient_user_id: str
    field_scope: list[str]
    status: str
    expires_at: str | None


# ---- Emergency ----
class EmergencyRuleIn(BaseModel):
    record_id: str
    recipient_user_id: str
    verification: str = "time-delay"
    delay_hours: int = 24
    field_scope: list[str] = []


class EmergencyRequestIn(BaseModel):
    rule_id: str


# ---- Flows ----
class FlowIn(BaseModel):
    record_id: str
    variant: str
    scenario: str = ""


class FlowStepIn(BaseModel):
    step: int
    status: str = "Completed"
    notes: str = ""
    person_meta: str = ""
    date: str | None = None
    reviewed: bool = False


class AuthorityIn(BaseModel):
    authority: bool
    authority_note: str = ""


# ---- Consent ----
class ConsentIn(BaseModel):
    purpose: str
    notice_version: str = "1.0"
    action: str = "grant"


# ---- AI gateway ----
class AIRequestIn(BaseModel):
    purpose: str
    classification: str  # metadata | consented | on-device
    needs_protected_plaintext: bool = False
