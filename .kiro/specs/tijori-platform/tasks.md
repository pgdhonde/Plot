# Tijori.ai — Implementation Plan

Tasks are dependency-aware and split into independently testable increments. Each task lists the requirements it satisfies (see `requirements.md`) and the design sections it implements (see `design.md`). `[deps: …]` lists prerequisite task numbers. Each task is sized to be built and verified on its own.

Legend: **(M)** MVP · **(S)** should · **(C)** could.

## Progress (updated 2026-10-07)

Done: 9 of 40 · Partial: 19 · Not started: 12. Ticked tasks are complete; every task has a **Status** line.

Built beyond this plan:
- Connected information for every category, with record names taken from the details entered.
- Readiness scoring per record and per category (task 36, extended).
- Encrypted attachments; bill and property-document scanning with on-device OCR (Android/iOS, Windows).
- IFSC lookup (bank name and branch) on the device.
- Vendor delivery to a user's Tijori ID with an encrypted inbox (see task 28).
- Verified signup by email (Gmail SMTP) and SMS (2Factor.in) — built, paused until keys are configured.

Suggested next: app screens for sharing, emergency access and the privacy centre; Alembic migrations (task 5) before real data, then Alembic migrations (task 5) before real data.

---

## Phase 0 — Foundations & Infrastructure

- [ ] 1. Repository, environments & IaC skeleton (M)
  - Set up monorepo layout (`/mobile` Flutter, `/web` Flutter Web, `/backend` FastAPI, `/infra` Terraform).
  - Provision dev/staging/prod via Terraform: PostgreSQL, Redis, S3-compatible bucket, event bus, Cloudflare in front, TLS 1.3.
  - **Test:** `terraform validate/plan` passes; environments reachable; TLS 1.3 verified.
  - _Reqs: R28; Design: §1, §11, §15_
  - **Status:** Not started. No `/infra` or `/web`; only local dev (SQLite) plus a production Dockerfile for the backend.

- [x] 2. CI/CD with security gates (M) [deps: 1]
  - Pipelines for build/test/lint; integrate SAST, DAST, SCA/dependency scanning, secret scanning; signed images; block on critical findings.
  - **Test:** a deliberately vulnerable dependency/commit is blocked by the pipeline.
  - _Reqs: R28; Design: §15_
  - **Status:** Done — GitHub Actions: ruff (incl. bandit rules), pytest, pip-audit, Trivy image scan, gitleaks, CodeQL, Dependabot, production-config guard. Not yet: signed images, DAST.

- [ ] 3. Observability baseline (M) [deps: 1]
  - Structured logging (PII-scrubbed), Prometheus metrics, OpenTelemetry tracing, Grafana dashboards, SIEM alert channel, health/readiness probes.
  - **Test:** a sample request produces a trace end-to-end and appears on dashboards; no protected plaintext in logs.
  - _Reqs: R28, R29; Design: §15_
  - **Status:** Not started. Health endpoint and security headers only; no metrics/tracing/dashboards.

- [ ] 4. FastAPI modular-monolith scaffold (M) [deps: 1]
  - App skeleton with module boundaries (auth, user/family, record, file, sharing, trusted-contact, emergency, notification, billing, partner, ai, audit, admin), ports/adapters, config & secrets management, RFC7807 errors.
  - **Test:** app boots; health endpoint green; module import boundaries enforced by a lint/arch test.
  - _Reqs: R28; Design: §1.2, §7_
  - **Status:** Partial — modular FastAPI app with routers per area and env-based config that refuses insecure production settings. Not yet: enforced module boundaries, RFC 7807 errors.

---

## Phase 1 — Identity, Keys & Authorization Core

- [ ] 5. Core data model & migrations (M) [deps: 4]
  - Implement entities from Design §3 (users, families, members, records, fields, crypto, wrapped DEKs, links, activity, continuity, documents, shares, consent, audit, emergency, flows) with sensitivity tags; indexing per §10; outbox table.
  - **Test:** migrations up/down; constraints and indexes created; sensitivity tag present on every stored attribute.
  - _Reqs: R6, R8; Design: §3, §10_
  - **Status:** Partial — SQLAlchemy models for most entities (incl. attachments, partner deliveries). Not yet: Alembic migrations (tables come from `create_all`), sensitivity tags, outbox table.

- [ ] 6. Authentication + MFA + sessions (M) [deps: 4,5]
  - Registration/login, TOTP/passkey/OTP second factor, short-lived JWT + rotating refresh, Redis sessions, lockout/rate-limit, revocation.
  - **Test:** MFA required; lockout after 5 failures; token rotation and revocation verified.
  - _Reqs: R5; Design: §4.5_
  - **Status:** Partial — login, refresh tokens, TOTP, lockout. Verified signup (email via Gmail SMTP + SMS via 2Factor.in) is built but **paused** (`TIJORI_VERIFY_SIGNUP`). Not yet: passkeys, Redis sessions, token revocation.

- [ ] 7. API gateway concerns (M) [deps: 6]
  - JWT validation, rate limiting/throttling, input sanitisation, routing, request audit logging at gateway.
  - **Test:** invalid/expired JWT rejected; throttling triggers; audit entry per request.
  - _Reqs: R5, R6, R29; Design: §1, §7_
  - **Status:** Partial — JWT validation and per-endpoint in-memory rate limits (partners, signup). Not yet: central gateway, per-request audit.

- [x] 8. On-device key generation + registration (M) [deps: 6]
  - Flutter: Argon2id KDF, ECC P-256 keypair, keystore/keychain storage, wrapped-private upload; backend `/keys` endpoints storing only public key + salt + wrapped blob.
  - **Test:** server stores no plaintext key/KEK/DEK (data audit); new-device re-derivation works; unit tests for KDF/wrap.
  - _Reqs: R1, R3; Design: §4.1_
  - **Status:** Done, different design — X25519 account key protected by a random User Root Key + recovery key, per-device keys (`/crypto/*`), instead of P-256 + Argon2 password KDF.

- [x] 9. Server-side RBAC + ABAC engine (M) [deps: 5,7]
  - Deny-by-default policy evaluation using server-derived family membership, roles, attributes (purpose, sensitivity, scope, expiry); never trust client-supplied family/role/ownership.
  - **Test:** client-tampered family/role/ownership cannot access data; policy unit + integration tests; new permissions default private.
  - _Reqs: R6, R7; Design: §2_
  - **Status:** Done — deny-by-default `authz` service; family/role from server state; 404 for invisible resources.

- [ ] 10. Multi-family & multi-generation membership (M) [deps: 9]
  - Family create/join, roles per family, workspace switch re-scoping, generational relationship model.
  - **Test:** user in two families cannot see cross-family data; switch re-evaluates authz.
  - _Reqs: R7; Design: §3_
  - **Status:** Partial — backend supports multiple families and members. Not yet: family switch / invite UI in the app, generational model.

---

## Phase 2 — Zero-Knowledge Records & Documents

- [x] 11. Client crypto library (AES-256-GCM + envelope) (M) [deps: 8]
  - Per-object random DEK, 96-bit unique nonce, GCM encrypt/decrypt, ECIES wrap/unwrap, crypto descriptor `{alg, key_version, nonce}`, version-aware.
  - **Test:** nonce uniqueness enforced; tag-failure rejected; known-answer vectors; round-trip encrypt/decrypt.
  - _Reqs: R2, R4; Design: §4.2, §4.3_
  - **Status:** Done — AES-256-GCM per field/file with fresh DEK, X25519+HKDF wrap, round-trip/tamper tests, cross-language test vector.

- [x] 12. Category schema service (26 categories) (M) [deps: 5]
  - Load `CATS`, `TYPE_FIELDS`, `TOPIC_GUIDES`, `FLOW_BLUEPRINTS`, `EXTRA_FLOWS` from prototype as reference data with per-field sensitivity; `/categories` API; pillar grouping.
  - **Test:** all 26 categories + subtypes/fields served; field sensitivity flags correct.
  - _Reqs: R8; Design: §3.2, §16_
  - **Status:** Done — 26 categories with types, fields, actions and related categories served by `/categories`.

- [ ] 13. Record CRUD with encrypted fields (M) [deps: 9,11,12]
  - Create/read/update records; sensitive fields stored as ciphertext + owner wrapped DEK; metadata (category, counts) server-readable.
  - **Test:** server never stores field plaintext; authz enforced; owner can decrypt locally.
  - _Reqs: R2, R6, R8, R10; Design: §3, §4.2_
  - **Status:** Partial — create, read, add/replace fields (`POST /records/{id}/fields`). Not yet: delete, edit screen in the app.

- [x] 14. Linked records & relationship graph (M) [deps: 13]
  - Bidirectional typed links; link existing or create-and-link; per-record access (link ≠ access).
  - **Test:** link visible from both records; linking does not leak protected content of the other record.
  - _Reqs: R9; Design: §3, §16_
  - **Status:** Done — typed links, family-wide links API, "Connected information" for all 26 categories (create-and-link).

- [ ] 15. Record sub-resources: plans, people, precautions, history, continuity (M) [deps: 13]
  - Kya Karna Hai (action plans w/ owner/date/status), Kaun Karega (assignees), precautions, immutable history, continuity instructions with triggers (encrypted).
  - **Test:** history append-only; continuity labelled as non-legal; plans roll up to dashboard.
  - _Reqs: R10, R11; Design: §3, §16_
  - **Status:** Partial — backend activities and continuity endpoints. Not yet: action plans, assignees, precautions, history UI.

- [ ] 16. Encrypted document upload/download (M) [deps: 11,13]
  - Scoped pre-signed upload of ciphertext; register metadata + wrapped DEK + checksum; download descriptor; client-side decrypt; size/type policy.
  - **Test:** plaintext never reaches server/object store; checksum verified; oversize/type rejected.
  - _Reqs: R12; Design: §4.2, §4.3, §8_
  - **Status:** Partial — attachments encrypted on device (name and content separately), images/PDF ≤ 10 MB, family-only, audited. Not yet: object storage + pre-signed URLs, checksums.

- [ ] 17. Encrypted local cache (SQLCipher-equivalent) (M) [deps: 11]
  - Flutter encrypted cache for decrypted records/schema; wipe on logout/lock; TTL/sync.
  - **Test:** cache file unreadable without key; wiped on lock; 60-FPS list rendering from cache.
  - _Reqs: R26, R28; Design: §9_
  - **Status:** Not started.

---

## Phase 3 — Activity, Sharing & Emergency Access

- [ ] 18. Tasks/alerts/risks/notifications + rollups (M) [deps: 13]
  - Activity model with kind/priority/due/assignee/amount/status; sensitive parts encrypted; category + dashboard rollups via materialized views.
  - **Test:** rollups correct from metadata only; sensitive notes encrypted.
  - _Reqs: R13; Design: §3, §9, §10_
  - **Status:** Partial — Activity tab, per-record "Tasks & reminders", home summary (overdue / this week / open). Tasks, reminders, alerts and risks with priority and due date; title and notes encrypted on device; complete, edit, delete. Not yet: assignees, amounts, server-side rollups (counts are computed on device).

- [ ] 19. Reminder/scheduler worker (M) [deps: 18, 24]
  - Schedule reminders on due/review dates via event bus; outbox-backed.
  - **Test:** reminder fires once per due item; survives bus outage via outbox.
  - _Reqs: R13, R24; Design: §8, §12_
  - **Status:** Partial — `python -m app.cli send-reminders` (run daily by cron/Task Scheduler) sends one email per user per day with counts of overdue / due-today / due-soon items; idempotent via `reminder_dispatches`; failed sends retried next run; audited. Phone reminders are scheduled on the device. Not yet: event bus/outbox, hosted scheduler.

- [x] 20. Granular sharing via envelope re-wrap (M) [deps: 11,13]
  - Record/field-scope grants; owner re-wraps DEK to recipient public key; expiry; revoke deletes recipient wrapped DEK; default private; consent + audit on each change.
  - **Test:** server never sees plaintext DEK; recipient sees only granted fields; expired/revoked denied; later-added fields stay private.
  - _Reqs: R6, R15; Design: §4.4_
  - **Status:** Done — share a record's chosen fields with a Tijori account by email (no email is sent); field keys re-wrapped on the sharer's phone; optional end date; re-sharing updates scope; revoke deletes the recipient's wrapped keys; initials of each recipient shown on the record; recipients read shared records under Inbox → Shared with you. Lookup is tied to an editable record, rate limited and audited.

- [ ] 21. Trusted contacts & invitations (M) [deps: 20]
  - Invite adviser/relative/provider by email; pending invite activates after signup + key setup; recipient preview of shared fields.
  - **Test:** invite without account stays pending until key established; preview matches grants exactly.
  - _Reqs: R16; Design: §4.4, §16_
  - **Status:** Partial — "People" list per family (family members and trusted contacts: name, email, relationship), offered right after creating the family and from the top bar. Records can only be shared with people on the list (enforced by the server); adding someone grants nothing by itself; people without an account show as "Not on Tijori yet" and become shareable once they sign up; removing someone revokes everything shared with them. Not yet: shared family workspaces (co-owners who manage the same records).

- [ ] 22. Emergency-access workflow (M) [deps: 20]
  - Pre-designate emergency recipients with pre-wrapped DEKs; request → verification (multi-party and/or time-delay with owner notice) → release; full audit; cannot bypass ZK.
  - **Test:** release limited to pre-wrapped material; verification enforced; all steps audited.
  - _Reqs: R17; Design: §4.6_
  - **Status:** Partial — basic backend rules/requests/release. Not yet: pre-wrapped DEKs for recipients, app UI.

- [ ] 23. Key rotation & crypto-agility migration worker (S) [deps: 11,20]
  - Version-aware re-wrap/re-encrypt background migration; abstraction for future hybrid/PQC key version.
  - **Test:** old-version objects readable during migration; new key version added without schema change.
  - _Reqs: R4; Design: §4, §8_
  - **Status:** Not started.

---

## Phase 4 — Async Platform, Notifications & Guided Flows

- [ ] 24. Event bus + transactional outbox + worker framework (M) [deps: 5]
  - Define events (Design §8); outbox pattern; idempotent consumers; autoscale on queue depth; no protected plaintext in events.
  - **Test:** events delivered at-least-once + idempotent; outbox drains after simulated bus outage; payload contains no protected data.
  - _Reqs: R27; Design: §8, §11, §12_
  - **Status:** Not started.

- [ ] 25. Notification service (push/email) (M) [deps: 24]
  - Deliver reminders/alerts with non-sensitive bodies; per-user prefs + quiet hours.
  - **Test:** bodies contain no protected data; preferences honoured.
  - _Reqs: R24; Design: §8_
  - **Status:** Partial — phone reminders via local notifications (9 AM the day before and on the due date; titles decrypted on device, optional "hide what is due"; honours lock-screen privacy); daily email summary via Gmail SMTP with counts only; per-user settings screen; record date fields get a date picker and an offer to add reminders. Server push via Firebase Cloud Messaging (HTTP v1) for shares, vendor deliveries and the daily summary — generic text only, device tokens per user, stale tokens removed, tapping opens the Inbox; switched on by adding google-services.json (app) and TIJORI_FCM_CREDENTIALS_FILE (backend). Not yet: quiet hours, iOS push setup (APNs key).

- [ ] 26. File-processing worker (M) [deps: 16,24]
  - Checksum/virus-scan on ciphertext; thumbnails/previews only from consented non-sensitive derivatives.
  - **Test:** worker never decrypts protected bytes; preview only when consented derivative provided.
  - _Reqs: R12, R23; Design: §6, §8_
  - **Status:** Not started.

- [ ] 27. Guided monetisation & emergency flows (M) [deps: 13,15]
  - 6-step blueprints + extra routes per category; authority gate before step ≥3; step outcome/evidence/person/date; roll into activity + dashboard; planning-only labelling.
  - **Test:** cannot complete later steps before authority recorded; progress persists on record; all 26 categories have blueprints.
  - _Reqs: R18; Design: §16_
  - **Status:** Partial — Guided help tab, "Guided plans" on each record, step-by-step plan screen. Six-step plans for every category action (8 written out: sell, rent/lease, loan, renew, claim, nominee, succession, transfer; the rest generic) plus "If something happens" for every category. Steps in order; "who can act" checkpoint before step 3; outcomes, people and authority note encrypted on device; planning-only notice. Not yet: rolling plan steps into Activity and the dashboard.

- [ ] 28. Partners & demo requests (S) [deps: 13,25]
  - Curated partner profiles by role; raise request against a record; no attribute disclosure unless separately shared; messaging/quote/demo payment with audit.
  - **Test:** partner receives zero record attributes without explicit share; request lifecycle + audit verified.
  - _Reqs: R19, R15; Design: §7, §8_
  - **Status:** Partial — vendor document delivery built: opt-in Tijori ID, partner API keys scoped by category, encrypted inbox, CLI onboarding (`backend/PARTNER_API.md`). Not yet: partner profiles, service/demo requests.

---

## Phase 5 — Privacy, AI Gateway & Compliance

- [ ] 29. Consent ledger, notice versioning, purpose limitation (M) [deps: 5,9]
  - Append-only consent ledger; notice versions; purpose check gate before processing; data minimisation filter.
  - **Test:** processing without valid consent denied; notice change triggers re-consent; ledger immutable.
  - _Reqs: R20; Design: §5_
  - **Status:** Partial — consent ledger endpoints. Not yet: notice versioning, purpose gate, app UI.

- [ ] 30. Data-principal rights engine (access/correction/erasure/portability) (M) [deps: 29, 20]
  - Export bundle (metadata + client-decryptable protected data); correction; erasure that deletes key material (ZK unrecoverable), subject to retention; portability within SLA.
  - **Test:** export machine-readable; after erasure protected data cannot be decrypted (keys gone); correction audited.
  - _Reqs: R21; Design: §5_
  - **Status:** Partial — export endpoint; **Delete account** in the app (password + typing DELETE): deletes every record the user created with all fields, keys, attachments, tasks, plans, links and shares; families where they are the only member; shares received; keys, devices, Tijori ID and settings; removes this account's keys from the device. Audit log kept (no content). Not yet: export in the app, correction, SLA tracking.

- [ ] 31. Grievance, retention, breach, DPIA, localisation, staged flags (M) [deps: 29,3]
  - Grievance tickets + SLA; retention worker purge/anonymise; breach-notification workflow with timers; DPIA artefacts; India localisation by region; feature flags for staged DPDP commencement.
  - **Test:** retention purges on schedule; breach workflow records timeline; data placed in India region; flags toggle provisions.
  - _Reqs: R22; Design: §5, §13_
  - **Status:** Not started.

- [x] 32. Immutable audit trail (hash-chained + WORM) (M) [deps: 5,3]
  - Hash-chained `AUDIT_EVENT` for auth/authz/sharing/emergency/consent/admin; WORM mirror; admin/compliance read-only views.
  - **Test:** tampering with an event breaks the chain and is detected; WORM copy immutable.
  - _Reqs: R29, R3; Design: §15_
  - **Status:** Done — hash-chained audit log covering auth, records, sharing, attachments, partner deliveries; chain verification walks hash links (fixed tie-ordering bug). Not yet: WORM mirror, admin views.

- [ ] 33. Privacy/AI gateway + purpose check (M) [deps: 29]
  - Gateway classifies data; allows metadata-only / explicitly consented selection / on-device only; denies protected plaintext without consent; logs purpose/classification/consent/model; on-device models for sensitive-adjacent features.
  - **Test:** request needing protected plaintext without consent denied + audited; metadata-only path allowed; on-device path never uploads plaintext.
  - _Reqs: R23; Design: §6_
  - **Status:** Partial — basic AI endpoint that refuses protected data without consent. Not yet: real AI features, on-device models.

- [ ] 34. Privacy management surface (S) [deps: 29,30,20,32]
  - User privacy centre: consents, active shares, access ledger, export/erase status, notice versions.
  - **Test:** surface reflects server state accurately; actions trigger correct backend flows.
  - _Reqs: R25; Design: §5, §16_
  - **Status:** Not started.

---

## Phase 6 — Clients, Dashboards & Hardening

- [ ] 35. Flutter mobile app shell & navigation (M) [deps: 8,12,13]
  - Bottom nav (Home / Kya Hai / Guided help / Activity), family switch, record tabs, 60-FPS lists, biometric unlock, offline encrypted cache integration.
  - **Test:** matches prototype flows; 60-FPS verified on reference device; MASVS checks pass.
  - _Reqs: R26, R28; Design: §9, §16_
  - **Status:** Partial — Home (readiness, activity summary), Kya Hai (categories, records, connected info, attachments, bill scan), Guided help, Activity, Inbox. Not yet: family switch, biometric unlock, offline cache.

- [x] 36. Dashboard & readiness scoring (S) [deps: 18,13]
  - Readiness indicator from metadata (records with ≥3 fields); pillar rollups; "measures information completeness only" disclaimer.
  - **Test:** score computed without decrypting protected data; matches rollup counts.
  - _Reqs: R14; Design: §9, §16_
  - **Status:** Done, extended — weighted per-record checks (fields + connected records), per-category scores with top gap, checklist on each record, explained in-app. Computed on device from field names only.

- [ ] 37. Flutter Web adviser/admin portal (S) [deps: 20,22,32]
  - Adviser view of shared fields (client-decrypt), admin operational views (no protected plaintext), audit/compliance read-only.
  - **Test:** admin cannot render protected plaintext; adviser sees only granted fields.
  - _Reqs: R3, R6, R29; Design: §2, §15_
  - **Status:** Not started.

- [ ] 38. Performance & scale validation (M) [deps: 13,16,20]
  - Load tests to p95 < 250 ms (normal) / < 150 ms (cached), 1k concurrent; indexing/caching tuning; horizontal-scale soak.
  - **Test:** SLOs met under target load with realistic latency budgets (no sub-ms assumptions).
  - _Reqs: R26; Design: §9, §10, §11, §14_
  - **Status:** Not started.

- [ ] 39. Disaster recovery drills & encrypted backups (M) [deps: 1,5,16]
  - Automated encrypted backups, cross-region replication, restore drill, DR runbooks; RPO ≤ 1h / RTO ≤ 4h.
  - **Test:** restore drill meets RPO/RTO; restored system serves ciphertext + wrapped DEKs so clients decrypt.
  - _Reqs: R27; Design: §13_
  - **Status:** Not started.

- [ ] 40. Security verification & penetration test (M) [deps: 35,37,33,32]
  - OWASP MASVS (mobile) + ASVS/API-Top-10 (backend) verification; CERT-In items; third-party pen test; remediate critical findings.
  - **Test:** verification checklists pass; no open critical/high findings before release.
  - _Reqs: R28; Design: §2, §15_
  - **Status:** Not started.

---

## Dependency Summary (critical path)

```
1 → 2,3,4
4 → 5,6
5 → 9,12,24,29,32
6 → 7,8
8 → 11
11 → 13,16,17,20,23
13 → 14,15,18,27
20 → 21,22,30,33
24 → 19,25,26,28
29 → 30,31,33,34
→ 35,36,37 → 38,39,40
```
MVP = all **(M)** tasks; **(S)/(C)** follow once the zero-knowledge core (8, 11, 13, 16, 20) and compliance core (29–33) are verified.
