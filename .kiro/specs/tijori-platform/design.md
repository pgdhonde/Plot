# Tijori.ai — Design

This document is the technical design for the requirements in `requirements.md`. It reflects the supplied secure architecture diagram (zero-knowledge + DPDP-compliant) and the mobile UX prototype.

---

## 1. Architecture Overview

### 1.1 High-level topology

```mermaid
flowchart LR
  subgraph Clients["Clients & Devices"]
    M["Flutter Mobile\n(local AES-256-GCM, keystore,\nSQLCipher cache, biometric)"]
    W["Flutter Web\n(adviser/admin portal)"]
  end

  subgraph Edge["Edge & Network Security"]
    CF["Cloudflare CDN"]
    WAF["WAF / DDoS / Bot\nTLS 1.3"]
  end

  subgraph GW["API Gateway"]
    JWT["JWT validation"]
    RL["Rate limiting / throttling"]
    RT["Routing"]
    AL["Audit logging / input sanitisation"]
  end

  subgraph Services["FastAPI Modular Monolith (service modules)"]
    AUTH["Auth (MFA, JWT, RBAC)"]
    USER["User / Family"]
    CAT["Category / Record"]
    CARD["Card / Asset"]
    FILE["File Metadata"]
    SHARE["Secure Sharing"]
    TC["Trusted Contact"]
    EMG["Emergency Access"]
    NOTIF["Notification"]
    BILL["Billing / Subscription"]
    PART["Partner / Vendor"]
    AI["AI & Insights (via Privacy Gateway)"]
    AUDIT["Audit & Compliance"]
    ADMIN["Admin"]
  end

  subgraph Data["Data Layer (encrypted at rest)"]
    PG[("PostgreSQL\nusers, families, records(ciphertext),\nwrapped DEKs, links, consent, audit")]
    OBJ[("S3/R2/Wasabi\nencrypted objects + wrapped DEKs")]
    REDIS[("Redis\nsessions, rate limits, OTP, cache")]
    SRCH[("OpenSearch / PG FTS\nencrypted-metadata index")]
  end

  subgraph Async["Async & Event Layer"]
    MQ["RabbitMQ / Redis Streams / Kafka"]
    WK["Workers: file-processing, key-mgmt,\nnotifications, reminders, audit, backup, analytics"]
  end

  subgraph PGate["Privacy / AI Gateway"]
    PCHK["Purpose check + classification"]
    AISAFE["AI/ML safety controls\n(metadata-only / consented / on-device)"]
  end

  M --> CF --> WAF --> JWT
  W --> CF
  JWT --> RL --> RT --> Services
  Services --> PG
  Services --> OBJ
  Services --> REDIS
  Services --> SRCH
  Services --> MQ --> WK
  AI --> PGate --> AISAFE
  Services --> AUDIT
```

### 1.2 Design tenets

- **Modular monolith first:** service modules in one deployable FastAPI app with clear internal boundaries (ports/adapters), enabling later extraction to services without rewriting domain logic.
- **Zero-knowledge by construction:** the server is a *ciphertext custodian + authorization authority*. All plaintext of protected data lives only on authorised devices.
- **Deny-by-default authorization** evaluated server-side on every request.
- **Crypto agility:** every encrypted object and key carries a version; algorithms are pluggable.

---

## 2. Security Boundaries & Trust Model

| Zone | Trust | Holds plaintext? | Notes |
|---|---|---|---|
| User device | Trusted (user) | Yes (transient, in-memory + keystore) | Keys never leave device unwrapped. |
| Edge (CF/WAF) | Semi-trusted | No | TLS 1.3 terminates to origin; no decryption of app payloads. |
| API gateway + services | Trusted for metadata & authz, **untrusted for protected plaintext** | No | Stores ciphertext + wrapped DEKs only. |
| Data layer | At-rest encrypted | No plaintext of protected data | SSE on object store; disk/column encryption; ZK ciphertext opaque. |
| Admin | Operational only | No | Cannot decrypt protected data (R3). |
| AI/LLM | Isolated via Privacy Gateway | Only consented/non-sensitive/on-device | R23. |

**Classification:** every stored attribute is tagged `sensitivity ∈ {protected, metadata}`. Protected ⇒ client-encrypted. Metadata ⇒ server-readable, minimised, non-identifying where possible.

---

## 3. Data Model

### 3.1 Core entities (PostgreSQL)

```mermaid
erDiagram
  USER ||--o{ FAMILY_MEMBER : has
  FAMILY ||--o{ FAMILY_MEMBER : contains
  USER ||--o{ USER_KEY : owns
  FAMILY ||--o{ RECORD : contains
  RECORD ||--o{ RECORD_FIELD : has
  RECORD ||--o{ RECORD_LINK : from
  RECORD ||--o{ ACTIVITY : has
  RECORD ||--o{ CONTINUITY_INSTRUCTION : has
  RECORD ||--o{ DOCUMENT : has
  OBJECT_CRYPTO ||--|| RECORD_FIELD : protects
  OBJECT_CRYPTO ||--|| DOCUMENT : protects
  WRAPPED_DEK }o--|| OBJECT_CRYPTO : wraps
  WRAPPED_DEK }o--|| USER_KEY : for
  SHARE_GRANT }o--|| RECORD : scopes
  SHARE_GRANT }o--|| USER : recipient
  CONSENT_LEDGER }o--|| USER : principal
  AUDIT_EVENT }o--|| USER : actor
  EMERGENCY_RULE }o--|| RECORD : covers
  FLOW_RUN }o--|| RECORD : plans

  USER { uuid id PK; citext email; text status; timestamptz created_at }
  USER_KEY { uuid id PK; uuid user_id FK; int version; text alg; bytea public_key; bytea wrapped_private_key; bytea kdf_salt; text kdf; timestamptz created_at; bool active }
  FAMILY { uuid id PK; text name_meta; text region; timestamptz created_at }
  FAMILY_MEMBER { uuid id PK; uuid family_id FK; uuid user_id FK; text role; jsonb attributes; timestamptz joined_at }
  RECORD { uuid id PK; uuid family_id FK; text category; text subtype_meta; uuid owner_user_id; text sensitivity; timestamptz created_at; timestamptz updated_at }
  RECORD_FIELD { uuid id PK; uuid record_id FK; text field_key; bytea ciphertext; uuid crypto_id FK; text sensitivity }
  OBJECT_CRYPTO { uuid id PK; text alg; text dek_wrap_alg; int key_version; bytea nonce; text checksum; timestamptz created_at }
  WRAPPED_DEK { uuid id PK; uuid crypto_id FK; uuid user_key_id FK; bytea wrapped_dek; int key_version; timestamptz created_at }
  RECORD_LINK { uuid id PK; uuid from_record FK; uuid to_record FK; text topic; timestamptz created_at }
  ACTIVITY { uuid id PK; uuid record_id FK; text kind; text priority; date due; uuid assignee; bytea ciphertext; uuid crypto_id FK; text status }
  CONTINUITY_INSTRUCTION { uuid id PK; uuid record_id FK; text trigger; bytea ciphertext; uuid crypto_id FK; uuid helper_ref }
  DOCUMENT { uuid id PK; uuid record_id FK; text object_key; bigint size; text content_class; uuid crypto_id FK }
  SHARE_GRANT { uuid id PK; uuid record_id FK; uuid recipient_user_id; jsonb field_scope; date expires_at; text status; timestamptz created_at }
  CONSENT_LEDGER { uuid id PK; uuid user_id FK; text purpose; text notice_version; text action; timestamptz at }
  AUDIT_EVENT { uuid id PK; uuid actor_user_id; text type; jsonb detail; text prev_hash; text hash; timestamptz at }
  EMERGENCY_RULE { uuid id PK; uuid record_id FK; uuid recipient_user_id; text verification; int delay_hours; jsonb field_scope }
  FLOW_RUN { uuid id PK; uuid record_id FK; text variant; text scenario; jsonb steps; bool authority; timestamptz created_at }
```

**Notes**
- `RECORD_FIELD.ciphertext`, `ACTIVITY.ciphertext`, `CONTINUITY_INSTRUCTION.ciphertext`, and `DOCUMENT` bytes are protected (ZK). Only `category`, `subtype_meta`, counts, dates classified non-sensitive, and structural ids are metadata.
- `WRAPPED_DEK` has one row per (object, recipient). The owner always has a row; shares add rows wrapped to recipient keys.
- `AUDIT_EVENT` is hash-chained (`hash = H(prev_hash || detail || at)`) for tamper evidence; also mirrored to append-only WORM storage.

### 3.2 Category model
26 categories (R8) are reference data (`category` enum + `category_schema` table) holding subtypes, field definitions, topic maps and flow blueprints imported from the prototype's `CATS`, `TYPE_FIELDS`, `TOPIC_GUIDES`, `FLOW_BLUEPRINTS`, `EXTRA_FLOWS`. Field definitions carry a `sensitivity` tag so clients know what to encrypt.

---

## 4. Cryptography Sequences

### 4.1 Key generation & registration (R1)

```mermaid
sequenceDiagram
  participant D as Device (Flutter)
  participant KS as OS Keystore
  participant S as Server (Auth/User)
  D->>D: Generate master secret (256-bit) + recipient keypair (ECC P-256 v1)
  D->>D: KDF(passphrase, salt) -> KEK (Argon2id)
  D->>D: wrapped_private = AES-GCM(KEK, private_key)
  D->>KS: store private_key + master secret (hardware-backed)
  D->>S: POST /keys {public_key, version, kdf_salt, wrapped_private}
  S->>S: persist USER_KEY (no plaintext key, no KEK)
  S-->>D: 201 Created
  Note over S: Server can never derive KEK or private key
```

### 4.2 Encrypt & upload a protected object (R2, R12)

```mermaid
sequenceDiagram
  participant D as Device
  participant S as Server (Record/File)
  participant O as Object Store
  D->>D: DEK = random AES-256; nonce = random 96-bit
  D->>D: ciphertext,tag = AES-256-GCM(DEK, plaintext, nonce)
  D->>D: wrapped_dek = ECIES_wrap(owner_pubkey, DEK)
  alt document
    D->>S: request upload path
    S-->>D: scoped pre-signed PUT
    D->>O: PUT ciphertext
    D->>S: POST /documents {object_key, crypto{alg,nonce,key_version}, wrapped_dek, checksum}
  else record field
    D->>S: POST /records/:id/fields {field_key, ciphertext, crypto, wrapped_dek}
  end
  S->>S: store OBJECT_CRYPTO + WRAPPED_DEK (owner)
  S-->>D: 201
```

### 4.3 Download & decrypt (R12)

```mermaid
sequenceDiagram
  participant D as Device
  participant S as Server
  participant O as Object Store
  D->>S: GET /documents/:id (authz: membership + grant)
  S->>S: evaluate RBAC/ABAC; find WRAPPED_DEK for this user_key
  S-->>D: {object_key via scoped GET, crypto, wrapped_dek}
  D->>O: GET ciphertext
  D->>D: DEK = ECIES_unwrap(private_key, wrapped_dek)
  D->>D: plaintext = AES-256-GCM-decrypt(DEK, ciphertext, nonce) [verify tag]
  Note over S,O: Server/object store never see DEK or plaintext
```

### 4.4 Sharing via envelope re-wrap (R15)

```mermaid
sequenceDiagram
  participant O as Owner Device
  participant S as Server (Sharing)
  participant R as Recipient Device
  O->>S: GET recipient public key (version N)
  S-->>O: recipient_pubkey, version
  O->>O: DEK = unwrap(own_priv, owner_wrapped_dek)
  O->>O: recip_wrapped = ECIES_wrap(recipient_pubkey, DEK)
  O->>S: POST /shares {record_id, field_scope, recip_wrapped_dek, expires_at}
  S->>S: create SHARE_GRANT (default private->explicit), WRAPPED_DEK(recipient), consent+audit
  R->>S: GET shared object
  S->>S: authz grant valid & not expired
  S-->>R: ciphertext ref + recip_wrapped_dek
  R->>R: DEK = unwrap(recip_priv, recip_wrapped_dek); decrypt
  Note over S: Server only moves ciphertext + wrapped DEKs
```
Revocation deletes recipient `WRAPPED_DEK` + sets grant `revoked`; owner is prompted to rotate the DEK for prior downloads.

### 4.5 Authentication sequence (R5)

```mermaid
sequenceDiagram
  participant D as Device
  participant GW as API Gateway
  participant A as Auth Service
  participant RD as Redis
  D->>A: POST /login (primary factor)
  A->>A: verify credential; check lockout
  A-->>D: MFA challenge (TOTP/passkey/OTP)
  D->>A: MFA response
  A->>RD: store session; issue access JWT (short) + refresh (rotating)
  A-->>D: tokens
  D->>GW: API call + access JWT
  GW->>GW: validate JWT, rate limit, sanitise
  GW->>A: (on refresh) rotate; revoke on logout/compromise
```

### 4.6 Emergency-access sequence (R17)

```mermaid
sequenceDiagram
  participant REQ as Emergency Recipient
  participant S as Emergency Access Service
  participant AP as Approver(s)/Timer
  participant O as Owner (notify)
  REQ->>S: Request emergency access (pre-defined rule)
  S->>O: Notify owner + start delay / approval window
  alt multi-party approval
    AP->>S: approve/deny
  else time-delay
    S->>S: wait delay_hours (owner may cancel)
  end
  S->>S: on satisfied -> release pre-wrapped WRAPPED_DEK(emergency recipient)
  S-->>REQ: ciphertext ref + emergency wrapped_dek
  REQ->>REQ: decrypt locally
  Note over S: Only material owner pre-wrapped is ever released; all steps audited
```

---

## 5. Consent & Privacy Architecture (R20–R22)

```mermaid
flowchart TB
  REQ[Request to process data] --> PC{Purpose check}
  PC -->|no valid consent| DENY[Deny + audit]
  PC -->|consent valid| MIN[Data minimisation filter]
  MIN --> PROC[Process]
  PROC --> AUD[Audit event]
  subgraph Ledger
    CG[Consent grant/withdraw] --> CL[(Consent ledger append-only)]
    NV[Notice versions]
  end
  PC -. reads .-> CL
  PC -. reads .-> NV
```

- **Consent ledger**: append-only, each entry `{principal, purpose, notice_version, action, at}`.
- **Rights engine**: access/export (assembles metadata + client-decryptable bundle), correction, erasure (also deletes `USER_KEY`/`WRAPPED_DEK` so ZK data is cryptographically unrecoverable), portability.
- **Retention worker**: purges/anonymises beyond policy.
- **Breach workflow**: contain → assess → notify (Data Protection Board + principals) with SLA timers; DPIA artefacts stored.
- **Localisation**: family data stored in India region; `region` on family drives placement.
- **Staged commencement**: provisions gated behind feature flags.

---

## 6. AI / Privacy Gateway (R23)

```mermaid
flowchart LR
  F[AI feature request] --> G[Privacy/AI Gateway]
  G --> C{Classify data}
  C -->|metadata only| OK1[Allow server-side AI]
  C -->|explicitly consented selection| CK{Consent for AI purpose?}
  CK -->|yes| OK2[Allow on selected data]
  CK -->|no| DENY[Deny + audit]
  C -->|protected plaintext needed| LOCAL{On-device possible?}
  LOCAL -->|yes| ODV[Run on-device model]
  LOCAL -->|no| DENY
```
AI invocations log `{purpose, classification, consent_ref, model, on_device?}`. Default stance: metadata-only; sensitive-adjacent features (duplicate/document detection) run on-device.

---

## 7. API Definitions (representative)

Base: `/api/v1`. All endpoints require JWT; authorization is server-side (R6).

| Method | Path | Purpose | Body / notes |
|---|---|---|---|
| POST | `/auth/register` | Register user | email + auth factor |
| POST | `/auth/login` / `/auth/mfa` | Login + MFA | returns tokens |
| POST | `/auth/token/refresh` | Rotate tokens | refresh token |
| POST | `/keys` | Register device key | `{public_key, version, kdf_salt, wrapped_private}` |
| GET | `/keys/:userId/public` | Fetch recipient pubkey | for sharing |
| GET | `/families` / POST `/families` | List/create families | |
| POST | `/families/:id/members` | Invite/add member | role, attributes |
| GET | `/categories` | 26 category schema | reference data |
| POST | `/records` | Create record | metadata + encrypted fields |
| GET | `/records/:id` | Read record | ciphertext + wrapped DEK (owner) |
| PATCH | `/records/:id` | Update fields | encrypted |
| POST | `/records/:id/links` | Link records | `{to_record, topic}` |
| POST | `/records/:id/activities` | Add task/alert/risk/notification | encrypted sensitive parts |
| POST | `/records/:id/continuity` | Continuity instruction | encrypted |
| POST | `/documents/upload-url` | Scoped upload path | returns pre-signed PUT |
| POST | `/documents` | Register encrypted doc | `{object_key, crypto, wrapped_dek, checksum}` |
| GET | `/documents/:id` | Download descriptor | ciphertext ref + wrapped DEK |
| POST | `/shares` | Create share | `{record_id, field_scope, recip_wrapped_dek, expires_at}` |
| DELETE | `/shares/:id` | Revoke share | deletes recipient wrapped DEK |
| POST | `/trusted-contacts/invite` | Invite adviser | email + scope |
| POST | `/emergency/rules` | Pre-designate emergency access | pre-wrapped DEKs |
| POST | `/emergency/requests` | Raise emergency request | triggers verification |
| GET | `/flows/:recordId` / POST `/flows` | Guided flow run | step progress |
| POST | `/consent` / GET `/consent` | Record/list consent | ledger |
| POST | `/privacy/export` / `/privacy/erase` | DPDP rights | async job |
| GET | `/audit` (admin) | Audit events | tamper-evident |

Error model: RFC 7807 problem+json; `403`/`404` on authz; `409` on version conflict (optimistic concurrency via `updated_at`/etag).

---

## 8. Event Definitions (Async Layer)

Topic/stream events (RabbitMQ / Redis Streams / Kafka):

| Event | Producer | Consumers | Payload (metadata-only) |
|---|---|---|---|
| `file_uploaded` | File svc | file-processing worker | object_key, size, content_class |
| `card_created` / `record_created` | Record svc | analytics, notification | record_id, category |
| `card_shared` | Sharing svc | notification, audit | grant_id, recipient_id |
| `trusted_contact_added` | TC svc | notification | contact_id |
| `reminder_due` | Scheduler | notification | activity_id, due |
| `emergency_access_requested` | Emergency svc | notification, audit, approvers | request_id |
| `payment_failed` | Billing | notification, billing worker | invoice_id |
| `consent_changed` | Privacy svc | audit, AI gateway cache | consent_id, purpose |
| `key_rotation_requested` | Key-mgmt | key-mgmt worker | user_id, from_version |

Workers: file-processing (checksum/virus-scan on ciphertext, metadata thumbnails from consented derivatives), key-management (rotation/migration), notification, reminder/scheduler, audit, backup/recovery, analytics. **No worker decrypts protected data.** Events never carry protected plaintext.

---

## 9. Caching Strategy (R26)

| Layer | Cache | Content | Invalidation |
|---|---|---|---|
| Client | SQLCipher encrypted cache | decrypted records (device-only), category schema | on sync / TTL; wiped on logout/lock |
| Edge | Cloudflare CDN | static assets, public reference | version/hash busting |
| Server | Redis | sessions, rate-limit counters, OTP, feature flags, hot metadata (counts, dashboards), category schema | TTL + explicit bust on write; cached-read SLO < 150 ms |
| DB | PG materialized views | dashboard rollups (metadata) | refresh on event |

Protected ciphertext is cacheable (it is opaque); wrapped DEKs are cached only client-side after unwrap in secure memory. Cached reads target the `< 150 ms` SLO; writes go through DB with event-driven cache busting.

---

## 10. Database Indexing Strategy

- `FAMILY_MEMBER (family_id, user_id)` unique; `(user_id)` for membership lookups.
- `RECORD (family_id, category)` composite for category listings; `(owner_user_id)`; partial index `(family_id) WHERE updated_at > now()-interval '30 days'` for dashboards.
- `RECORD_FIELD (record_id)`; `RECORD_LINK (from_record)`, `(to_record)`.
- `ACTIVITY (record_id, status, due)` for rollups and reminders.
- `SHARE_GRANT (recipient_user_id, status)`, `(record_id)`; partial `WHERE status='active'`.
- `WRAPPED_DEK (crypto_id, user_key_id)` unique.
- `CONSENT_LEDGER (user_id, purpose, at)`; `AUDIT_EVENT (actor_user_id, at)`, `(type, at)`; BRIN on `at` for time-range scans.
- Search: encrypted-metadata index in OpenSearch/PG FTS over non-sensitive labels only (no protected plaintext indexed).
- Use connection pooling (PgBouncer), read replicas for read-heavy dashboards, and partition large append-only tables (`AUDIT_EVENT`, `ACTIVITY`) by month.

---

## 11. Scaling Architecture (R26)

```mermaid
flowchart LR
  LB[CF LB] --> API1[FastAPI pod 1]
  LB --> API2[FastAPI pod N]
  API1 --> PGP[(PG primary)]
  API2 --> PGR[(PG read replicas)]
  API1 --> R[(Redis cluster)]
  API1 --> Q[(Event bus)]
  Q --> W1[Worker pool autoscaled]
  PGP --> PGR
```

- Stateless FastAPI pods behind Cloudflare → autoscale on CPU/RPS; sessions in Redis.
- PostgreSQL primary + read replicas; vertical first, then partitioning/sharding by `family_id` toward 1M users.
- Workers autoscale on queue depth. Object store scales independently.
- Horizontal path: extract hot modules (file, sharing, notification) to independent services; the modular-monolith boundaries make this a lift, not a rewrite.

---

## 12. Failure Modes & Graceful Degradation (R27)

| Dependency | Failure | Behaviour |
|---|---|---|
| Redis | down | fall back to DB for authz/session (degraded latency), reject only if integrity-critical |
| Event bus | down | enqueue to DB outbox; workers drain on recovery (reminders delayed, never lost) |
| Object store | unavailable | reads 503 with retry; uploads queued client-side |
| AI gateway | down | AI features disabled; core unaffected |
| PG replica lag | high | route critical reads to primary; dashboards show staleness |
| Key service | down | block new shares/rotations; reads of existing wrapped DEKs continue |

Patterns: timeouts + circuit breakers + exponential backoff; idempotency keys on writes; transactional outbox for events; health/readiness probes; bulkheads per module.

---

## 13. Disaster Recovery (R27)

- **RPO ≤ 1h / RTO ≤ 4h.** Continuous WAL archiving + cross-region replication for PG; cross-region replication for object store; Redis is cache-only (rebuildable).
- Automated **encrypted** backups (server-side; ZK ciphertext remains opaque). Backup encryption keys in KMS/HSM, separate from app.
- Scheduled restore drills verifying integrity and ability to serve ciphertext + wrapped DEKs so clients can still decrypt.
- Runbooks + regular DR game-days; backup/recovery worker monitors success and alerts on failure.

---

## 14. Performance SLOs (R26)

| Operation | SLO |
|---|---|
| Normal API (p95) | < 250 ms |
| Cached read (p95) | < 150 ms |
| Error rate | < 0.1% 5xx (error budget tracked) |
| Flutter frame | 60 FPS primary flows |
| Availability | 99.9% core API |
| Export/erase job | within DPDP-defined SLA |

No sub-millisecond network assumptions; targets measured against realistic India-region latency budgets.

---

## 15. Observability & Secure SDLC (R28–R29)

- **Logging**: centralized (ELK/OpenSearch), structured, PII-scrubbed, no protected plaintext.
- **Metrics/traces**: Prometheus + Grafana; OpenTelemetry traces across gateway→service→DB.
- **SIEM + alerting**: auth anomalies, authz denials spikes, emergency-access events.
- **Audit**: hash-chained `AUDIT_EVENT` mirrored to WORM; admin and compliance read-only views.
- **CI/CD**: SAST + DAST + SCA/dependency scan gating on critical; secret scanning; signed images; IaC (Terraform) with policy checks; least-privilege IAM; TLS 1.3; pen-test before major releases.

---

## 16. Mapping to the UX Prototype

- Bottom nav Home / Kya Hai / Guided help / Activity ↔ dashboard, category/record, flows, activity APIs.
- Record tabs (Kya Hai / Kya Karna Hai / Kaun Karega / Precautions / History) ↔ R10 record sub-resources.
- Topic maps & "link category" ↔ `RECORD_LINK` + category topic schema.
- Adviser access / recipient preview ↔ sharing + trusted-contact APIs with field-scope grants.
- Guided flows (6 steps, authority gate, documents to locate, people, process references) ↔ `FLOW_RUN` + flow blueprints.
- Partners & demo requests/payments ↔ partner + billing services.
- All sensitive field values and documents shown in the prototype map to **protected** storage; counts/readiness map to **metadata**.
