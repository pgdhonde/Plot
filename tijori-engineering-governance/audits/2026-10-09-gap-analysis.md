# Tijori.ai — Gap Analysis Against Engineering Governance Baseline

| | |
|---|---|
| Date | 2026-10-09 |
| Scope | `backend/` (FastAPI), `mobile/` (Flutter: Android, iOS, Windows), `.github/workflows/` |
| Baseline | `tijori-engineering-governance/CLAUDE.md` and the ten documents in `docs/` (status: *proposed*) |
| Method | Static review of source, configuration and tests; evidence gathered by reading code at the cited lines |
| Code changed | **None.** No code, schema, cryptographic protocol or dependency was modified for this audit |
| Reviewer | Claude (AI assistant). **This is not an independent security review**, a penetration test or a cryptographic audit; governance `docs/README.md` requires qualified human review for crypto/auth decisions |

---

## 1. Executive summary

The codebase implements the core zero-knowledge idea correctly at a high level: field values, files, task notes and plan notes are encrypted on the device with a fresh AES‑256‑GCM key per item, the server stores ciphertext, and server-side authorization is default-deny with a meaningful set of negative tests. Several production safeguards already exist (production-config validator, security headers, hash-chained audit log, scoped partner keys, account deletion).

However, it does **not** yet conform to the governance baseline in areas the baseline treats as release-blocking:

1. **Sensitive plaintext reaches the server** through record titles that the app derives from encrypted field values (insurer, lender, scanned address). This breaks the core zero-knowledge invariant.
2. **The cryptographic envelope is an ad-hoc construction** (static‑static X25519 + fixed HKDF context, no associated data, no recipient-key authentication). The ZK spec explicitly rejects this pattern and requires an approved, reviewed protocol (e.g. HPKE) with AAD binding and key-substitution protection.
3. **There is no usable recovery path.** The recovery key is generated but never shown; there is no device-linking UI. A lost or overwritten device means permanent data loss (this has already occurred in testing).
4. **Platform foundations required by the baseline are missing:** no Alembic migrations (SQLite + `create_all`), no outbox/queue (email, SMS and push are sent inside request handlers), process-local rate limiting, audit events committed outside the business transaction, no pagination.
5. **Process gates are not in force:** all recent work (124 files) is uncommitted, so CI has never run on it; no CODEOWNERS or branch-protection evidence; GitHub Actions are not pinned to commit SHAs.

| Severity | Count |
|---|---|
| Critical | 5 |
| High | 9 |
| Medium | 18 |
| Low | 8 |

**Release recommendation:** not ready for production or real user data. Phase 0 and the ADRs in Phase 1 (section 6) are prerequisites for any beta with real family information.

> **Disclosure.** Several findings concern features built during the current development session at the product owner's request (e.g. **C1** record titles derived from the first field, **M9** decrypted PDF preview files, the alarm/notification features). They are reported here on the same terms as all other code.

---

## 2. Evidence baseline (commands actually run, 2026-10-09)

| Check | Command | Result |
|---|---|---|
| Backend tests | `.venv\Scripts\python -m pytest -q` (in `backend`) | **85 passed** (77 test functions incl. parametrised) |
| Backend lint (ruff E9, F, B, S) | `.venv\Scripts\ruff check app tests` | All checks passed |
| App static analysis | `flutter analyze` (in `mobile`) | No issues found |
| App tests | `flutter test` | **54 passed** |
| Git state | `git status` | 124 changed/untracked paths; last commit `1dd2390`; **CI has not run on current code** |

**Not tested / not possible in this audit:** PostgreSQL behaviour, multi-worker deployment, load/soak, DAST, penetration testing, real device lock-screen/backup behaviour on iOS, Windows DPAPI storage guarantees, CI workflows on GitHub (never executed for current code), cryptographic soundness proofs.

---

## 3. Strengths (keep these)

- Client-side encryption of field values, attachments (name and content separately), activity titles/notes and plan notes — `mobile/lib/core/crypto_service.dart:360-410`.
- Server never receives private keys, root keys or DEKs in plaintext; `/crypto/*` stores only wrapped material — `backend/app/api/crypto.py` header.
- Default-deny authorization helpers with family membership derived from server state — `backend/app/services/authz.py`; negative tests across records, sharing, attachments, activities, flows, contacts, deliveries.
- Sharing re-wraps per-field DEKs client-side; revocation deletes the recipient's wrapped DEKs; sharing restricted to the family's people list (server-enforced) — `backend/app/api/sharing.py`.
- Production configuration refuses insecure secrets, wildcard CORS, SQLite and missing providers — `backend/app/core/config.py` validator; security headers and docs disabled outside development — `backend/app/main.py`.
- Tamper-evident hash-chained audit log with chain verification — `backend/app/services/audit.py`.
- Per-account key storage on device with server public-key verification at login (prevents cross-account key mix-ups) — `mobile/lib/core/secure_store.dart`, `mobile/lib/state/app_state.dart` `_bindDeviceStorageToUser`.
- Account deletion with password re-auth, cascading deletion, integrity tested with FK enforcement — `backend/app/services/account_deletion.py`, `tests/test_delete_account.py`.
- Push notifications carry generic text only; OCR and IFSC/date logic run on device.

---

## 4. Findings

Format: **ID — Title** · Severity · Area · Approval needed (A = architect/ADR, S = security/crypto reviewer, L = privacy/legal, E = engineering lead).

### Critical

#### C1 — Sensitive values leak to the server as plaintext record titles
- **Severity:** Critical · **Area:** Zero-knowledge, Privacy · **Approval:** A, L (metadata classification ADR)
- **Files:** `mobile/lib/screens/add_connected_record_screen.dart:166, 379-384` (`_titleFrom` copies the first filled field value); `mobile/lib/screens/add_record_screen.dart:98` (scanned address → title); `backend/app/models/__init__.py:241` (`title_meta` plaintext column, comment "non-sensitive label").
- **Evidence:** a connected record's title is set to the first field value (e.g. "HDFC Ergo", lender name, policy holder); a scanned property document sets the record name to the first lines of the property address. Both are sent as `title_meta` and stored unencrypted. `title_meta` is also returned to share recipients and shown in the partner inbox.
- **Risk:** violates the core invariant "backend does not possess plaintext of protected content" (ZK spec, CLAUDE.md non-negotiables). A database breach, backup leak or insider exposes institution names and home addresses for every family.
- **Remediation:** (1) immediately stop deriving titles from field values; (2) move the user-visible title into the encrypted payload and keep only an opaque/neutral server label (or none); (3) write a client-side migration that re-encrypts existing titles and blanks `title_meta`; (4) classify every remaining plaintext metadata column (category, subtype, field names, due dates, contact names/emails, relationship names) in an ADR with an explicit disclosure decision.
- **Required tests:** backend test that `title_meta` never equals or contains any submitted field value; client test that `createRecord` sends no field-derived title; migration test on existing records.

#### C2 — No recipient public-key authentication (server can substitute keys)
- **Severity:** Critical · **Area:** Key management, Sharing · **Approval:** A, S
- **Files:** `mobile/lib/state/app_state.dart:2484-2488` (share: recipient key taken from server response); `backend/app/api/sharing.py` `find_share_recipient`; `backend/app/api/deliveries.py` `partner_recipient_key`; `mobile/lib/state/app_state.dart:905` (own key trusted from `/crypto/profile`). No fingerprint, signature or pinning anywhere (`grep fingerprint|verifyKey` → none).
- **Risk:** a malicious or compromised server (or anyone with DB write access) can return its own public key; the sharer's device then wraps DEKs to the attacker, defeating zero knowledge for every share and every vendor delivery. ZK spec: "protect against malicious key substitution by server".
- **Remediation:** ADR for key authenticity: device-signed key bundles, trust-on-first-use pinning of contacts' keys stored client-side, human-verifiable safety numbers/QR comparison for family members, alerts on key change; key transparency log as a later step.
- **Required tests:** key-substitution test (server returns different key → client refuses or warns); pinned-key change detection; cross-recipient envelope swap rejection.

#### C3 — Ciphertext has no associated data (AAD) binding
- **Severity:** Critical · **Area:** Zero-knowledge crypto · **Approval:** A, S
- **Files:** `mobile/lib/core/crypto_service.dart:370, 396, 455, 533` (`_aead.encrypt/decrypt` called without `aad`).
- **Risk:** the server (or attacker with DB access) can move a ciphertext between fields, records or families (e.g. swap "Nominee" values, relabel a field) and the client will decrypt it as authentic. ZK spec requires AAD binding tenant/family, record identity, field, schema version and purpose.
- **Remediation:** envelope v2 with canonical AAD (version, family_id, record_id, field_key or object purpose), algorithm/version byte in the envelope, dual-read of v1/v2 during migration, client-side re-encryption job.
- **Required tests:** swapped-field and swapped-record ciphertext rejection; wrong-family rejection; v1/v2 compatibility; known-answer vectors.

#### C4 — Ad-hoc key-wrapping protocol instead of an approved construction
- **Severity:** Critical · **Area:** Zero-knowledge crypto · **Approval:** A, S (qualified cryptographic review mandatory)
- **Files:** `mobile/lib/core/crypto_service.dart:431-470` (`_wrapDek`: X25519 between the account's **static** key and the recipient key, including wrapping to oneself), `:549-566` (HKDF with constant salt "tijori" and constant info "tijori-dek-wrap-v1", no recipient/sender/context binding); `backend/tools/partner_send.py` (vendor variant uses an ephemeral key but the same KDF context).
- **Risk:** ZK spec: "Bare X25519 ECDH is not authenticated encryption or a complete protocol… choose a reviewed library/protocol rather than composing ad hoc". Static‑static wrapping gives the same KEK for every DEK between two parties (relies solely on random nonces), provides no sender authentication beyond an embedded key, and lacks domain separation per object.
- **Remediation:** adopt HPKE (RFC 9180, Base or Auth mode) or libsodium sealed boxes plus signatures via a maintained library; include sender/recipient identities and object context in the KDF/AAD; version the envelope; obtain qualified cryptographic review before production.
- **Required tests:** KATs for the chosen construction; cross-implementation vectors (keep the existing partner vector test pattern); tamper/rewrap/replay tests; migration from v1.

#### C5 — No working recovery or multi-device path (permanent data loss)
- **Severity:** Critical · **Area:** Key management, Availability · **Approval:** A, S, product owner
- **Files:** `mobile/lib/state/app_state.dart` (`recoveryKeyForBackup` is set at setup but never displayed — `grep recoveryKeyForBackup lib/screens lib/widgets` → none); no device-linking screens although `backend/app/api/crypto.py` exposes `/devices/enroll`; `mobile/lib/screens/home_shell.dart` shows only a "can't open your encrypted details" banner.
- **Evidence:** during this session an account's keys were overwritten on a shared Windows device (since fixed by per-account storage) and that account's data became unrecoverable.
- **Risk:** any device loss, reinstall, OS reset or storage corruption destroys all of a family's data — directly contrary to the product's purpose and the ZK spec's "define recovery modes".
- **Remediation:** ADR for recovery modes; show and confirm the recovery key at signup (with re-display/rotation in settings); restore-with-recovery-key flow; device linking with out-of-band code verification (ties into C2); recovery drills in QA.
- **Required tests:** lost-device restore; wrong recovery secret; linking with mismatched code rejected; recovery does not grant access without the secret.

### High

#### H1 — Session tokens lack rotation, revocation and claim validation
- **Severity:** High · **Area:** Authentication · **Approval:** A, S
- **Files:** `backend/app/core/security.py:41-70` (HS256, no `iss`/`aud`, `jti` generated but never stored); `backend/app/core/config.py:26-28` (access 120 min, refresh 30 days); `backend/app/api/auth.py:~990` refresh issues a new token without invalidating the old one; logout is client-only (`mobile/lib/state/app_state.dart` `logout`).
- **Risk:** a stolen refresh token stays valid for 30 days even after logout or password change; no refresh-reuse detection; no device/session revocation (Auth spec requirements).
- **Remediation:** short access tokens (5–15 min); server-side refresh-token families with rotation and reuse detection; revoke on logout, password change and account deletion; validate `iss`/`aud`; session/device list with revoke; consider asymmetric signing (EdDSA/ES256) with key rotation.
- **Required tests:** refresh reuse → family revoked; logout invalidates refresh; expired/tampered/wrong-audience tokens rejected.

#### H2 — Insecure behaviour when the environment variable is missing
- **Severity:** High · **Area:** Security configuration · **Approval:** E
- **Files:** `backend/app/core/config.py:18` (`environment = "development"` by default); development-only paths: unverified `/auth/register` (`auth.py` register), OTP and email printed to console (`backend/app/services/notifications.py` `_dev_console`, `send_email`), `/docs` and OpenAPI enabled, wildcard CORS and SQLite accepted.
- **Risk:** deploying without `TIJORI_ENVIRONMENT=production` silently enables verification bypasses and secret printing ("no debug bypasses", CLAUDE.md).
- **Remediation:** default to `production` (fail closed) and require an explicit `development` flag locally; or refuse to start when `environment` is unset outside a dev marker.
- **Required tests:** settings without env → production validation applies; `/auth/register` 404 by default.

#### H3 — No database migrations; SQLite default
- **Severity:** High · **Area:** Architecture, Database · **Approval:** A
- **Files:** `backend/app/core/db.py:34` (`Base.metadata.create_all`); no `alembic/` directory; `backend/app/core/config.py` default `sqlite:///./tijori.db`.
- **Risk:** schema changes cannot be applied to existing databases (new columns are silently missing — several features were designed around this limitation); no reversible, tested migrations as the DB standard requires; SQLite behaviour differs from PostgreSQL (FK enforcement, locking, types).
- **Remediation:** Alembic baseline from current models; PostgreSQL for CI and dev (docker compose); expand/contract migration policy; migration tests in CI.
- **Required tests:** upgrade/downgrade on a representative fixture DB; PostgreSQL integration suite.

#### H4 — External calls made synchronously inside request handlers; no outbox or queue
- **Severity:** High · **Area:** Architecture, Scalability, Reliability · **Approval:** A
- **Files:** `backend/app/api/auth.py:425-426, 1261-1263` (SMTP/2Factor during signup/resend); `backend/app/api/sharing.py:219` and `backend/app/api/deliveries.py:210` (FCM push during the request); `backend/app/services/reminders.py` (daily job run manually via CLI, no scheduler).
- **Risk:** slow or failing providers block API workers and degrade login/sharing; no retries with idempotency; violates "transactional outbox, idempotent consumers" and "no blocking tasks in API handlers".
- **Remediation:** outbox table written in the same transaction; worker (e.g. RQ/Celery/Arq) delivering email/SMS/push with retries and idempotency keys; scheduled reminders job.
- **Required tests:** provider outage does not fail the business request; outbox drains after recovery; exactly-once effect per event.

#### H5 — Audit events not atomic with the change and globally serialised
- **Severity:** High · **Area:** Audit, Integrity, Scalability · **Approval:** A, S
- **Files:** `backend/app/services/audit.py:24` (tip found via `hash NOT IN (SELECT prev_hash …)` — full-table scan per event), `:48` (separate `commit()` after the business commit); note in code that concurrent writers can fork the chain.
- **Risk:** a crash between the business commit and the audit commit loses audit evidence; concurrent writers on PostgreSQL can fork the chain; O(n) write cost grows with every event.
- **Remediation:** write audit rows in the same transaction; monotonic sequence + advisory lock or per-family chains; periodic anchoring/export to WORM storage; PII-free detail schema (see M5).
- **Required tests:** rollback leaves no partial audit; concurrent writers keep a valid chain; tamper detection.

#### H6 — Misleading "cryptographic erasure" endpoint
- **Severity:** High · **Area:** Privacy, Compliance claims · **Approval:** L, S
- **Files:** `backend/app/api/privacy.py:106-118` (`/privacy/erase` deletes only `UserKey` rows — the server's copy of public keys — sets status "erased" and returns "protected data is unrecoverable").
- **Risk:** the claim is false: ciphertext and wrapped DEKs remain and stay decryptable by the user's device keys/recovery material; on PostgreSQL the delete would also fail on `wrapped_deks` foreign keys. DB standard: "cryptographic erasure claims require proof of no remaining usable key copies".
- **Remediation:** remove or replace with the account-deletion service; correct user-facing and API wording; document deletion across backups.
- **Required tests:** erasure removes all records/blobs/keys; wording/contract test.

#### H7 — Android release builds signed with the debug key
- **Severity:** High · **Area:** Mobile supply chain · **Approval:** E
- **Files:** `mobile/android/app/build.gradle.kts:35` (`signingConfig = signingConfigs.getByName("debug")` for release).
- **Risk:** anyone with the widely available debug key can produce an "update" that installs over a release build on side-loaded devices; not acceptable for distribution.
- **Remediation:** release keystore in a secrets manager / Play App Signing; CI signing step; never commit keystores.
- **Required tests:** CI check that release artifacts are not debug-signed.

#### H8 — Recent work never passed through CI; no enforced review gates
- **Severity:** High · **Area:** CI/CD, Process · **Approval:** E
- **Files:** working tree (124 uncommitted paths); `.github/` has no `CODEOWNERS`; no evidence of branch protection.
- **Risk:** the workflows (`backend-ci.yml`, `mobile-ci.yml`, `security.yml`) have never validated current code; high-risk changes (crypto/auth/sharing) have had no independent human review, which CI/CD gates require.
- **Remediation:** commit in reviewable slices; enable branch protection with required checks; add `CODEOWNERS` for `backend/app/api/{auth,crypto,sharing}.py`, `mobile/lib/core/crypto_service.dart`, `.github/`; independent reviewer for high-risk PRs.
- **Required tests:** CI green on `main`; required-check enforcement verified.

#### H9 — Custom stand-in cipher inside the production package; server tests don't exercise the real envelope
- **Severity:** High · **Area:** Crypto hygiene, Testing · **Approval:** S
- **Files:** `backend/app/crypto/envelope.py:27-45` (`aes_like_encrypt`: SHA-based keystream XOR + truncated HMAC), used by tests through `tests/conftest.py` `DeviceCrypto`; module also hosts `audit_hash` used in production.
- **Risk:** a home-made cipher ships in the server package (CLAUDE.md: "no custom cryptographic primitives"); backend "zero-knowledge" tests validate the stand-in rather than the AES-GCM/X25519 envelope the app actually uses, so they cannot catch envelope regressions.
- **Remediation:** move the stand-in to `tests/` (or replace with the real construction via `cryptography`), keep `audit_hash` separately; add cross-implementation vectors generated by the Dart client for server-side contract tests.
- **Required tests:** server suite runs against real-envelope vectors.

### Medium

| ID | Finding | Files / evidence | Remediation | Tests | Approval |
|---|---|---|---|---|---|
| M1 | Rate limiting and lockout counters are process-local | `backend/app/core/ratelimit.py:17` (in-memory dict) | Redis-backed limiter shared by workers; persist lockouts | multi-worker limit test | A |
| M2 | No pagination; N+1 queries on list endpoints | `backend/app/api/records.py:381` + `_serialize` (2 queries per field per record); activities/flows/contacts similar | cursor pagination with caps; eager-loading/joins; query-count tests | query-count assertions, load test | E |
| M3 | Attachments stored as base64 JSON in the database | `backend/app/api/attachments.py`, `RecordAttachment.content_ciphertext`; 10 MB limit, no ciphertext hash | object storage with short-lived signed URLs, streamed upload, size+hash validation, opaque keys | upload/download authz, hash mismatch, oversize | A |
| M4 | Plaintext metadata beyond titles (contacts' names/emails, relationship labels, category/subtype, field names, due dates, display names) | `backend/app/models/__init__.py:1091-1092` (`family_contacts.email/name`), `:273` `field_key`, `:317` `due` | classify in ADR (C1); encrypt names/labels where feasible; minimise | metadata inventory test | A, L |
| M5 | PII and network data in audit details; secrets printed in development | `backend/app/api/auth.py:720-721` (email, mobile), `backend/app/api/deliveries.py:89` (IP); `notifications.py` dev prints OTP and email bodies | ids/hashes only in audit; redact; dev printing behind explicit flag (see H2) | log-redaction test | L |
| M6 | Member role is free text | `backend/app/schemas/__init__.py:263-265` (`role: str = "member"`) | `Literal["owner","member","viewer","adviser"]` + policy table | invalid role 422; escalation tests | S |
| M7 | Account enumeration | signup 409 "email already registered" (`auth.py` signup_start); contact status "active/pending" reveals accounts | uniform responses; send-to-channel confirmations; rate limits | enumeration tests | S |
| M8 | MFA optional and TOTP secret stored in plaintext; no step-up for sensitive actions | `backend/app/models/__init__.py:93` `totp_secret`; sharing, device add, export lack step-up | encrypt TOTP secrets with server KMS; step-up for share/export/device/recovery | step-up negative tests | S |
| M9 | Decrypted files and scan images written to device storage | `mobile/lib/widgets/attachments_section.dart:89, 225-226` (decrypted PDFs in temp dir, cleared on next visit); picker cache copies | in-app PDF rendering from memory; immediate deletion; exclude from backups | file-residue test | S |
| M10 | Android backups enabled by default; no screenshot/app-switcher protection | `mobile/android/app/src/main/AndroidManifest.xml` (no `allowBackup="false"`/extraction rules; no `FLAG_SECURE`) | disable or scope backups; `FLAG_SECURE` on sensitive screens; iOS equivalents | manual MASVS checks | S |
| M11 | Windows key storage not assessed | `flutter_secure_storage_windows` (DPAPI file under `%APPDATA%`); multi-user PC behaviour, backups | platform assessment ADR; document guarantees; consider Windows Hello-bound keys | platform test plan | A, S |
| M12 | Emergency access incomplete | `backend/app/api/emergency.py` (no pre-wrapped recipient keys; "release" only flips status) | design per ZK spec (opt-in, delay, verification, pre-wrapped keys) before exposing | abuse/timing tests | A, S, L |
| M13 | Backend not layered; routers query the DB directly | all `backend/app/api/*.py` use `select()` in handlers | introduce application/repository layers per module, starting with records/sharing | unit tests per layer | A |
| M14 | Inconsistent error shape, no correlation/request IDs | FastAPI default `{"detail": ...}`; no request-ID middleware | standard error envelope + request IDs in logs | contract tests | E |
| M15 | Actions not pinned to SHAs; no lockfile for Python | `.github/workflows/*.yml` (`@v4`, `@0.28.0`); `backend/pyproject.toml` ranges only | pin SHAs (Dependabot updates them); `uv lock`/`pip-tools` lockfile; audit the lockfile | CI enforcement | E |
| M16 | No type checking | no mypy/pyright in CI or config | mypy (strict on new code) in CI | CI gate | E |
| M17 | Test gaps vs required layers | no client crypto KATs beyond one partner vector; no PostgreSQL integration; no OpenAPI/contract tests; no E2E; no load/soak; minimal Flutter widget tests | add per `SECURE_CODING_AND_TESTING_STANDARD.md` §Required test layers | — | E |
| M18 | Privacy programme artefacts missing | no data inventory/ROPA, retention schedule, DSR workflow beyond export/delete, processor list (Google FCM, Razorpay IFSC, 2Factor, Gmail SMTP) | data inventory, retention, DPAs, DPDP legal review | — | L |

### Low

| ID | Finding | Files / evidence | Remediation | Approval |
|---|---|---|---|---|
| L1 | bcrypt instead of Argon2id | `backend/app/core/security.py:30-36` | migrate on next login to Argon2id | S |
| L2 | Deprecated FastAPI `on_event` startup | `backend/app/main.py` | lifespan handler | E |
| L3 | Governance starter workflow inactive (sits in sub-folder) | `tijori-engineering-governance/.github/workflows/quality-security.yml` | merge useful steps into root workflows | E |
| L4 | No SBOM/provenance; no DAST environment | `.github/workflows` | SBOM (syft), provenance, staging + ZAP | E |
| L5 | Partner API without mTLS / IP allowlists | `backend/app/api/deliveries.py` | mTLS or allowlists for partners | S |
| L6 | Third-party lookups from device (IFSC → Razorpay) | `mobile/lib/core/field_lookups.dart` | keep user-initiated + disclosed; list as processor | L |
| L7 | iOS push/alarms not configured; Firebase `firebase_core` uses legacy Kotlin plugin | `mobile/ios`, build warnings | APNs setup; track plugin update | E |
| L8 | Development helpers in repo (`run_phone.ps1`, adb reverse) | `mobile/run_phone.ps1` | keep dev-only; document | E |

---

## 5. Cross-check against mandatory adversarial tests (Auth spec)

| Required test | Status |
|---|---|
| User A reads/edits User B; different family | Covered for records, activities, flows, contacts, attachments, sharing |
| Guessed sequential ID | IDs are UUID hex; not explicitly tested |
| Invalid JWT / forged role | Invalid token tested; forged role not applicable (roles server-side) but free-text roles (M6) untested |
| ID substitution in nested APIs | Partially (activities/flows by id) |
| Removed user | Revoked share tested; removed member not tested |
| Expired/replayed invite | No invitation flow yet |
| Signed URL replay/expiry | No signed URLs yet (M3) |
| Admin cross-tenant misuse | No admin surface yet |
| Member-created privilege escalation | Not tested |
| Key envelope cross-recipient swap | **Not tested** (C2/C3) |
| Bulk list/filter APIs | Family lists tested for outsiders; pagination absent |

---

## 6. Prioritised remediation roadmap

### Phase 0 — Stop the bleeding (no protocol change; engineering-lead approval)
1. **C1 (part 1):** stop deriving titles from field values and scanned addresses; neutral default titles. *(Code change, no schema change.)*
2. **H2:** fail-closed default environment; dev behaviours behind explicit flag.
3. **H6:** retire or correct `/privacy/erase` wording; point to account deletion.
4. **M5:** remove email/mobile/IP from audit details; redact dev logging.
5. **H7, M10:** release signing setup; disable/scope Android backups; `FLAG_SECURE` on record screens.
6. **H8, M15, M16:** commit in reviewable slices, enable branch protection + CODEOWNERS, pin Actions to SHAs, add a lockfile and mypy.
7. **H9:** move the stand-in cipher into `tests/`.

### Phase 1 — Architecture decisions (ADRs + independent crypto/security review before implementation)
| ADR | Covers | Reviewers |
|---|---|---|
| ADR-001 Metadata classification & minimisation | C1 (part 2), M4, M18 | Architect, privacy/legal |
| ADR-002 Envelope v2: AAD binding, HPKE, versioning, migration | C3, C4, H9 | Architect, **qualified cryptographer** |
| ADR-003 Public-key authenticity & device trust | C2, M11 | Architect, security, cryptographer |
| ADR-004 Recovery modes & device linking | C5 | Architect, security, product owner |
| ADR-005 Session & token model | H1, M8, L1 | Architect, security |
| ADR-006 Persistence & migrations (PostgreSQL, Alembic) | H3 | Architect |
| ADR-007 Async work: outbox & workers, scheduled jobs | H4 | Architect |
| ADR-008 Audit log design (atomicity, ordering, WORM, PII) | H5, M5 | Architect, security |
| ADR-009 Document storage (object storage, signed URLs, hashing) | M3, M9 | Architect, security |

### Phase 2 — Implement approved designs (each a HIGH RISK change with threat model)
Order: ADR-006 (migrations) → ADR-005 (sessions) → ADR-002/003 (envelope v2 + key authenticity, with dual-read migration) → ADR-004 (recovery/device linking) → ADR-007/008 (outbox, audit) → ADR-009 (documents) → M1, M2, M6, M7, M12, M13, M14.

### Phase 3 — Assurance before high-trust launch
KAT and cross-implementation crypto vectors; PostgreSQL integration and migration tests; OpenAPI contract tests including old-client compatibility; E2E (signup, share, revoke, recovery, lost device, deletion); load/soak per `SCALABILITY_PERFORMANCE_NFR.md`; staging DAST; MASVS/ASVS verification; independent penetration test; DPDP legal review; backup/restore drill.

---

## 7. Items requiring explicit human decision (not to be filled autonomously)
Per `ZERO_KNOWLEDGE_CRYPTO_SPEC.md` §Unresolved decisions: library/protocol choice (HPKE implementation), recipient key authentication model, device-bound vs exportable keys (incl. Windows), password/recovery KDF parameters, AAD canonicalisation, emergency-access escrow boundaries, migration of existing v1 ciphertext, metadata privacy trade-offs, key-rotation UX. Additionally: whether existing test data may be discarded rather than migrated (simplifies ADR-002/006 considerably).
