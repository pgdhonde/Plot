# Tijori.ai — Requirements

**Product:** Tijori.ai — Secure Family Information, Continuity & Support Platform
**Clients:** Flutter mobile (Android/iOS), Flutter Web (adviser/admin portal)
**Backend:** FastAPI modular monolith, PostgreSQL, Redis, encrypted S3-compatible object storage, async event layer, background workers
**References:** Supplied mobile UX prototype (`tijori-native-mobile-ui`) and the supplied *TIJORI.AI – Secure Family Data Management Platform* architecture diagram.

---

## 1. Introduction

Tijori.ai lets multi-generational families record, organise, protect and hand over their most important information — assets, documents, obligations, relationships, continuity instructions and emergency plans — across **26 interconnected categories**. Sensitive family content is protected by a **true zero-knowledge architecture**: encryption keys are generated on the user's device, sensitive data and documents are encrypted locally before upload, and servers and administrators are cryptographically unable to read protected family data.

The platform is designed for privacy-by-design and **India DPDP Act 2023** compliance, for scale (100k registered / 1k concurrent initially, horizontally scalable toward 1M), and for crypto agility toward future post-quantum migration.

### 1.1 Definitions

| Term | Meaning |
|---|---|
| **Record** | A single family-information entry in one of the 26 categories (e.g. a property, a policy). |
| **DEK** | Data Encryption Key — a per-object random AES-256 key that encrypts one record payload or one document. |
| **KEK / Master Key** | Key Encryption Key derived on-device that wraps the user's private key material. |
| **Recipient key pair** | Versioned asymmetric key pair (ECC P-256 initially) used for envelope encryption when sharing. |
| **Zero-knowledge (ZK) data** | Field-level sensitive content and document bytes encrypted client-side; the server stores only ciphertext + wrapped DEKs. |
| **Metadata** | Non-sensitive attributes the server may read (category id, record id, timestamps, counts, non-sensitive labels explicitly marked non-sensitive). |
| **Family** | A membership group; a user may belong to multiple families and multiple generations. |
| **Trusted contact** | A person (adviser, relative, provider) granted scoped, revocable access. |
| **Consent ledger** | Append-only record of consent grants/withdrawals tied to purpose and notice version. |

### 1.2 Requirement conventions

- Each requirement has a user story and **testable acceptance criteria** in EARS form (`WHEN <trigger> THE SYSTEM SHALL <response>`).
- "Protected data" = zero-knowledge data. "Metadata" = server-readable non-sensitive data.
- Priorities: **(M)** MVP / must, **(S)** should, **(C)** could.

---

## 2. Zero-Knowledge Cryptography & Key Management

### R1 — On-device key generation (M)
**User story:** As a family member, I want my encryption keys created on my own device so that no server or administrator can read my protected data.

**Acceptance criteria**
1. WHEN a user completes first-time setup THE SYSTEM SHALL generate, on-device, (a) a random 256-bit master secret, (b) a recipient asymmetric key pair (ECC P-256, version 1).
2. WHEN keys are generated THE SYSTEM SHALL derive the KEK from the user's passphrase/biometric-unlocked secret using a memory-hard KDF (Argon2id) with per-user random salt.
3. THE SYSTEM SHALL store the private key material only in the OS secure keystore/keychain (Android Keystore / iOS Keychain), never in plaintext app storage.
4. WHEN keys are generated THE SYSTEM SHALL upload to the server ONLY: the public recipient key, its version, the KDF salt, and the wrapped (encrypted) private key blob — never the plaintext private key, master secret, or KEK.
5. THE SYSTEM SHALL be able to re-derive keys on a new device from the user's recovery credentials without the server ever possessing plaintext key material.

### R2 — Per-object encryption with AES-256-GCM (M)
**User story:** As a user, I want each record and document encrypted with its own key so that compromise of one object cannot decrypt others.

**Acceptance criteria**
1. WHEN sensitive record fields or a document are prepared for upload THE SYSTEM SHALL generate a unique random DEK (AES-256) per object.
2. THE SYSTEM SHALL encrypt payload bytes with AES-256-GCM using a unique random 96-bit nonce per encryption operation and SHALL never reuse a (DEK, nonce) pair.
3. THE SYSTEM SHALL authenticate ciphertext with the GCM tag and SHALL reject on tag-verification failure.
4. WHEN encryption completes THE SYSTEM SHALL wrap the DEK with the owner's public recipient key (envelope encryption) and upload ciphertext + wrapped DEK + nonce + algorithm/key-version metadata.
5. THE SYSTEM SHALL store, for every encrypted object, a crypto descriptor: `{alg, dek_wrap_alg, key_version, nonce, created_at}` to support versioning and migration.

### R3 — Server never holds plaintext keys or DEKs (M)
**Acceptance criteria**
1. THE SYSTEM SHALL store only wrapped DEKs and ciphertext for protected data; a code/data audit SHALL show no table/column or object field containing plaintext DEKs, private keys, or master secrets.
2. WHEN an administrator queries any protected record through any admin tool THE SYSTEM SHALL return only ciphertext and metadata and SHALL NOT be able to render plaintext.
3. THE SYSTEM SHALL log any decryption-key-related server operation as an immutable audit event (none should ever decrypt protected content).

### R4 — Crypto agility & post-quantum readiness (S)
**Acceptance criteria**
1. THE SYSTEM SHALL version all keys and crypto descriptors so that algorithms can be upgraded without data loss.
2. WHEN a new algorithm/key version is introduced THE SYSTEM SHALL support reading objects at older versions and re-wrapping/re-encrypting during a background migration.
3. THE SYSTEM SHALL define an abstraction allowing a future hybrid classical+PQC (e.g. X25519+ML-KEM) recipient scheme to be added as a new key version without schema change.

---

## 3. Authentication & Authorization

### R5 — Multi-factor authentication (M)
**User story:** As a user, I want strong authentication so that only I can access my account.

**Acceptance criteria**
1. WHEN a user signs in THE SYSTEM SHALL require a primary factor and support a second factor (TOTP / passkey / OTP) with MFA enforced for admin and adviser roles.
2. THE SYSTEM SHALL support biometric/PIN unlock on-device gated by the OS secure keystore.
3. WHEN issuing sessions THE SYSTEM SHALL issue short-lived JWT access tokens and rotating refresh tokens, validate them at the API gateway, and support revocation.
4. WHEN 5 consecutive failed sign-ins occur for an identity THE SYSTEM SHALL apply rate limiting / lockout and emit a security event.

### R6 — Server-side RBAC + ABAC (M)
**User story:** As the platform, I must enforce authorization on the server so that clients cannot escalate privileges.

**Acceptance criteria**
1. THE SYSTEM SHALL derive family membership, ownership and roles from server-side state only and SHALL NEVER trust family IDs, ownership flags, or role values supplied by the client.
2. WHEN any request accesses a record THE SYSTEM SHALL verify (a) the authenticated subject is a member of the record's family or holds a valid share grant, and (b) RBAC role + ABAC attributes (purpose, sensitivity, share scope, expiry) permit the operation.
3. WHEN authorization fails THE SYSTEM SHALL return 403/404 (not-found to avoid existence disclosure where appropriate) and emit an audit event.
4. THE SYSTEM SHALL default every new permission and share to **private** (deny-by-default).

### R7 — Multi-family & multi-generation membership (M)
**Acceptance criteria**
1. THE SYSTEM SHALL allow a user to belong to multiple families with distinct roles per family.
2. WHEN a user switches the active family workspace THE SYSTEM SHALL scope all reads/writes to that family and re-evaluate authorization server-side.
3. THE SYSTEM SHALL model generational relationships (parent/child/guardian) and allow role inheritance rules configurable per family without exposing cross-family data.

---

## 4. The 26 Categories & Family Information Model

### R8 — All 26 interconnected categories (M)
**User story:** As a family member, I want to organise everything across the 26 categories from the prototype so that nothing important is lost.

**Acceptance criteria**
1. THE SYSTEM SHALL support exactly these 26 categories: `property, insurance, vehicles, investments, bank, savings, loans, crypto, jewellery, collectibles, companies, legal, evidence, wills, contacts, relatives, friends, caution, providers, health, history, emergency, pets, secrets, digital, recipes`.
2. THE SYSTEM SHALL group categories into life pillars: *Wealth & assets, Business & legal, Family & support, Health & care, Digital & legacy* (per prototype).
3. WHEN a record is created THE SYSTEM SHALL support its category-specific subtypes and fields (as enumerated in the prototype's `CATS`, `TYPE_FIELDS`, and `TOPIC_GUIDES`).
4. THE SYSTEM SHALL treat record field values and documents as protected (zero-knowledge) by default, while category id, record id, subtype label, and counts MAY be stored as metadata where explicitly classified non-sensitive.

### R9 — Linked records & relationship graph (M)
**User story:** As a user, I want to connect related records (a property to its loan, insurance, lawyer) so my family sees the full picture.

**Acceptance criteria**
1. WHEN a user links two records THE SYSTEM SHALL create a bidirectional typed link and SHALL make the link visible from both records.
2. THE SYSTEM SHALL support linking an existing record or creating-and-linking a new record under a topic (per prototype topic maps).
3. WHEN a linked record is shared or restricted THE SYSTEM SHALL evaluate access per-record (a link SHALL NOT by itself grant access to the linked record's protected content).

### R10 — Kya Hai / Kya Karna Hai / Kaun Karega / Precautions / History (M)
**User story:** As a user, I want each record to carry what it is, what to do, who does it, what to avoid, and what was done before.

**Acceptance criteria**
1. THE SYSTEM SHALL store per record: details (Kya Hai), action plans (Kya Karna Hai) with status/owner/date, assigned people (Kaun Karega), precautions (Kya Nahi Karna Hai), and history (Pehle Kya Kiya Hai) as described in the prototype tabs.
2. WHEN an action plan is saved THE SYSTEM SHALL record responsible person, target date and status and SHALL surface it in category and dashboard summaries.
3. THE SYSTEM SHALL append an immutable history entry whenever a record is created or materially updated.

### R11 — Family continuity instructions (M)
**Acceptance criteria**
1. THE SYSTEM SHALL let an owner record continuity instructions with a trigger ("After my death", "If I am unavailable", "If I am incapacitated", "On a specified event"), free text, and a nominated helper.
2. THE SYSTEM SHALL store continuity instructions as protected data.
3. THE SYSTEM SHALL present continuity instructions as planning notes clearly labelled as not replacing a will or legal authority.

---

## 5. Documents, Tasks, Alerts & Activity

### R12 — Encrypted document upload/download (M)
**User story:** As a user, I want to upload documents that are encrypted before they leave my device.

**Acceptance criteria**
1. WHEN a user selects a document THE SYSTEM SHALL encrypt the bytes on-device (R2) before any upload.
2. THE SYSTEM SHALL upload ciphertext to S3-compatible storage via a short-lived scoped pre-signed/credentialed path and store object metadata (size, content-type class, checksum of ciphertext) server-side.
3. WHEN a document is downloaded by an authorised user THE SYSTEM SHALL deliver ciphertext + wrapped DEK and the client SHALL decrypt locally; the server SHALL never receive the plaintext or the unwrapped DEK.
4. THE SYSTEM SHALL generate server-side thumbnails/previews ONLY from client-provided, consented non-sensitive derivatives (never by decrypting protected content server-side).
5. WHEN an upload exceeds policy size/type limits THE SYSTEM SHALL reject it with a clear error.

### R13 — Tasks, alerts, risks, notifications (M)
**Acceptance criteria**
1. THE SYSTEM SHALL support activity items of kind Task, Alert, Risk, Notification with priority, due date, assignee, amount, status and notes, linked to a record.
2. WHEN an activity's due/review date approaches THE SYSTEM SHALL schedule a reminder via the reminder/scheduler worker.
3. THE SYSTEM SHALL roll up open tasks, risks and alerts to the category view and family dashboard.
4. WHEN activity text/amounts are sensitive THE SYSTEM SHALL treat them as protected data.

### R14 — Readiness scoring (S)
**Acceptance criteria**
1. THE SYSTEM SHALL compute a family information readiness indicator from non-sensitive metadata (e.g. count of records with ≥3 completed fields) WITHOUT decrypting protected content.
2. THE SYSTEM SHALL clearly state the score measures information completeness, not legal or financial readiness.

---

## 6. Sharing, Trusted Contacts & Emergency Access

### R15 — Granular family/adviser sharing with envelope encryption (M)
**User story:** As an owner, I want to share exact fields/records with an adviser so they see only what I choose.

**Acceptance criteria**
1. THE SYSTEM SHALL allow sharing at record and field granularity; new fields added later SHALL remain private unless explicitly shared.
2. WHEN a user shares protected data THE SYSTEM SHALL re-wrap the object's DEK to the recipient's current public recipient key (envelope encryption) on-device and upload the recipient-wrapped DEK; the server SHALL never see the plaintext DEK.
3. THE SYSTEM SHALL support access expiry dates and SHALL deny access after expiry.
4. WHEN a share is revoked THE SYSTEM SHALL delete the recipient's wrapped DEK(s) and emit an audit event, and the recipient SHALL lose the ability to decrypt newly fetched objects. (Owners SHALL be advised to rotate the DEK for already-downloaded content.)
5. THE SYSTEM SHALL default all sharing to private and record each grant/revocation in the audit + consent ledger.

### R16 — Trusted contacts & invitations (M)
**Acceptance criteria**
1. THE SYSTEM SHALL let an owner invite a provider/adviser/relative by email and manage their shared categories, records and attributes.
2. WHEN an invitee without an account is invited THE SYSTEM SHALL create a pending invitation and activate access only after the invitee signs up and establishes their recipient key pair.
3. THE SYSTEM SHALL provide a recipient preview showing exactly which fields are shared.

### R17 — Emergency access workflow (M)
**User story:** As a family, we need emergency access to critical information under defined conditions without breaking zero-knowledge.

**Acceptance criteria**
1. THE SYSTEM SHALL let an owner pre-designate emergency recipients and the records/fields available to them, wrapped to the emergency recipient's key in advance.
2. WHEN an emergency-access request is raised THE SYSTEM SHALL enforce a configurable verification path (e.g. multi-party approval and/or time-delay with owner notification) before releasing the pre-wrapped material.
3. THE SYSTEM SHALL emit immutable audit events for every emergency-access request, approval, denial and release.
4. THE SYSTEM SHALL NOT allow emergency access to bypass zero-knowledge (release is only of material the owner pre-wrapped to the emergency recipient).

---

## 7. Monetisation & Guided Emergency Flows

### R18 — Guided monetisation & emergency flows (M)
**User story:** As a family, we want step-by-step guided plans (sell, claim, transmit, close, handover) per category.

**Acceptance criteria**
1. THE SYSTEM SHALL provide per-category guided flows (6-step blueprints and extra routes per prototype `FLOW_BLUEPRINTS`/`EXTRA_FLOWS`) that save progress against a record.
2. WHEN a flow requires authority (step ≥3) THE SYSTEM SHALL require the user to record who confirmed authority before marking later steps complete.
3. THE SYSTEM SHALL store each step's outcome/evidence reference, responsible person and date, and roll flow progress into the record's activity and dashboard.
4. THE SYSTEM SHALL clearly label flows as planning checklists, not confirmation of legal authority or completed transactions.

### R19 — Partners & demo requests (S)
**Acceptance criteria**
1. THE SYSTEM SHALL present curated partner profiles by role and allow a family to raise a service request against a record.
2. WHEN a partner request is created THE SYSTEM SHALL NOT disclose any record attributes to the partner unless separately shared via R15.
3. THE SYSTEM SHALL coordinate request messaging, quotes and payments through billing/subscription + partner services with audit trails.

---

## 8. Privacy, Consent & DPDP Compliance

### R20 — Consent ledger, notice & purpose limitation (M)
**User story:** As a Data Principal, I want control over how my data is processed per DPDP.

**Acceptance criteria**
1. THE SYSTEM SHALL maintain an append-only consent ledger recording purpose, notice version, timestamp, grant/withdrawal and principal identity.
2. WHEN data is processed for a purpose THE SYSTEM SHALL verify a valid, un-withdrawn consent exists for that purpose (purpose limitation).
3. WHEN a notice changes THE SYSTEM SHALL version the notice and re-request consent where required.
4. THE SYSTEM SHALL practise data minimisation: only data necessary for the stated purpose is collected/retained.

### R21 — Data principal rights: access, correction, erasure, portability (M)
**Acceptance criteria**
1. THE SYSTEM SHALL let a principal request access/export of their data (machine-readable export of metadata and client-decryptable protected data).
2. THE SYSTEM SHALL support correction and update of personal data.
3. WHEN erasure is requested and legally permissible THE SYSTEM SHALL erase/anonymise personal data and remove key material so protected data becomes unrecoverable, subject to retention obligations.
4. THE SYSTEM SHALL support data portability export within a defined SLA.

### R22 — Grievance, retention, breach, DPIA, audit (M)
**Acceptance criteria**
1. THE SYSTEM SHALL provide a grievance mechanism with tracked tickets and a defined response SLA.
2. THE SYSTEM SHALL enforce configurable retention policies and automatically purge/anonymise beyond retention.
3. WHEN a breach is detected THE SYSTEM SHALL run a breach-notification workflow (contain, assess, notify Data Protection Board / affected principals per DPDP) with timestamps.
4. THE SYSTEM SHALL support DPIA documentation and maintain an immutable, tamper-evident audit trail of security- and privacy-relevant events.
5. THE SYSTEM SHALL support India data localisation for stored family data.
6. THE SYSTEM SHALL be designed for staged DPDP Act/Rules commencement (feature flags for provisions becoming enforceable over time).

---

## 9. AI / LLM Privacy Gateway

### R23 — AI never receives protected plaintext by default (M)
**User story:** As a user, I want AI features that never leak my protected data.

**Acceptance criteria**
1. THE SYSTEM SHALL route all AI/LLM requests through a dedicated privacy/AI gateway that performs a purpose check and classification before any processing.
2. THE SYSTEM SHALL permit AI to operate only on (a) non-sensitive metadata, (b) data the user explicitly selected and consented to share for that AI purpose, or (c) on-device decrypted data processed locally.
3. WHEN an AI request would require protected plaintext without explicit consent THE SYSTEM SHALL deny it and emit an audit event.
4. THE SYSTEM SHALL log AI purpose, data classification and consent reference for every AI invocation.
5. THE SYSTEM SHALL prefer on-device/local processing for sensitive-adjacent features (e.g. document detection) where feasible.

---

## 10. Notifications, Partners & Privacy Management (cross-cutting)

### R24 — Notifications (M)
**Acceptance criteria**
1. THE SYSTEM SHALL deliver reminders and alerts via a notification service (push/email) using only non-sensitive content in the notification body.
2. THE SYSTEM SHALL respect per-user notification and quiet-hours preferences.

### R25 — Privacy management surface (S)
**Acceptance criteria**
1. THE SYSTEM SHALL provide a user-facing privacy centre to view consents, active shares, access ledger, export/erase requests and notice versions.

---

## 11. Non-Functional Requirements

### R26 — Performance & scale (M)
**Acceptance criteria**
1. THE SYSTEM SHALL meet p95 API latency < 250 ms for normal operations and < 150 ms for cached reads under nominal load.
2. THE SYSTEM SHALL support ≥ 100,000 registered users and ≥ 1,000 concurrently active users initially, horizontally scalable toward 1,000,000 users.
3. THE Flutter clients SHALL render at 60 FPS for primary flows and maintain a responsive encrypted local cache (SQLCipher-equivalent).
4. Performance targets SHALL use realistic network/compute budgets; the system SHALL NOT assume sub-millisecond internet latency.

### R27 — Reliability & disaster recovery (M)
**Acceptance criteria**
1. THE SYSTEM SHALL target RPO ≤ 1 hour and RTO ≤ 4 hours with cross-region replication and regular DR drills.
2. THE SYSTEM SHALL perform automated encrypted backups and SHALL test restore of encrypted backups.
3. THE SYSTEM SHALL define graceful degradation for dependency failures (cache, queue, storage, AI).

### R28 — Security standards & secure SDLC (M)
**Acceptance criteria**
1. THE mobile clients SHALL follow OWASP MASVS; the backend/API SHALL follow OWASP ASVS and API Security Top 10; CERT-In requirements SHALL be met where applicable.
2. THE SYSTEM SHALL enforce TLS 1.3 everywhere, strict secrets management (no secrets in code/images), and least-privilege IAM.
3. THE CI/CD pipeline SHALL run SAST, DAST, dependency/SCA scanning and SHALL block on critical findings; penetration testing SHALL be performed before major releases.
4. THE SYSTEM SHALL emit centralized logs, metrics and traces (observability) and SHALL maintain SIEM alerting and an incident-response plan.

### R29 — Observability & auditability (M)
**Acceptance criteria**
1. THE SYSTEM SHALL maintain immutable (append-only, tamper-evident) audit logs for authentication, authorization decisions, sharing, emergency access, consent and admin actions.
2. THE SYSTEM SHALL provide dashboards/alerts for availability, latency SLOs, error budgets and security events.

---

## 12. Out of scope (initial)

- Real payment settlement with external PSPs beyond demo/sandbox flows (billing abstraction only initially).
- Legal/financial advice; the platform records information and plans only.
- Non-India regulatory regimes beyond the extensibility hooks noted for localisation and notice versioning.
