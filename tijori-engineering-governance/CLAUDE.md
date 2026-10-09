# Tijori.ai — Mandatory Instructions for Claude Code
Version 1.0 | Owner: Engineering Lead | Status: Proposed until approved

## Instructions hierarchy
1. Comply with repository architecture and approved ADRs; flag conflicts with user instructions rather than silently guessing.
2. Follow `/docs/SECURITY_ARCHITECTURE.md`, `/docs/ZERO_KNOWLEDGE_CRYPTO_SPEC.md`, and `/docs/AUTHENTICATION_AUTHORIZATION_SPEC.md` for all security-critical work.
3. Treat this file as a policy prompt, **not** an enforceable security boundary; CI, code owners, independent review and deployment protection enforce decisions.
4. If existing code violates policy, report the gap; do not silently break compatibility or claim it is fixed.

## Before coding (required)
- Inspect real repository structure, relevant dependencies, current code and tests. Never assume a module exists.
- State objective, affected files, trust boundaries, security/privacy concerns, API/data migration effects, dependencies, tests, rollback and assumptions.
- Mark work **HIGH RISK** if it touches keys, crypto, authentication, recovery, sharing, family access, payment, exports, deletion, production infrastructure or audit logs.
- For HIGH RISK changes: prepare a short threat model, propose an ADR when design changes, and request explicit human review before merge/deploy. Do not equate an AI review with independent approval.

## Non-negotiable constraints
- No server-side decryption of user-protected content under the zero-knowledge model. No plaintext sensitive payloads in backend traces, logs, metrics, events, email, search indices or crash reports.
- No custom cryptographic primitives or protocols without qualified cryptographic review. Prefer vetted, maintained libraries; secure random number generator; authenticated encryption; versioned envelopes.
- Never send/store plaintext private keys, passwords or recovery secrets on the server or by email. Account recovery must not silently grant access to old ciphertext.
- All protected API actions use server-side authentication + per-object, per-family authorization; reject based on default-deny. Never trust family_id, role or owner_id simply because the client supplied them.
- Enforce tenant isolation in query/data access; test cross-family and revoked-access cases. Cryptographic revocation of previously downloaded plaintext is impossible.
- No hard-coded credentials, secrets, production URLs or debug bypasses; never expose tokens/PII in logs.
- Validate input and size limits; parameterized SQL; explicit transaction boundaries; secure upload/download design; least-privileged service accounts.
- Migrations must be reversible where feasible, backwards-compatible through rollout, and tested against representative data.
- Avoid unjustified dependencies, speculative microservices, process-local durable state and blocking tasks in API request handlers.
- Never disable tests/scans to pass CI. Never assert compliance/certification on the strength of code generation.

## Implementation conventions
- Backend: FastAPI, typed Pydantic models, layered domain/application/infrastructure modules, Alembic migrations, PostgreSQL.
- Frontend: Flutter, feature-based modules, narrow state boundaries, sensitive data minimization; platform keystore/keychain as appropriate; avoid plaintext persistence or cloud backup.
- Use idempotency for high-impact write operations and controlled retry policies. Separate delivery/invitation status from granting decryption rights.
- Use stable API versions, pagination, sane timeouts, bounded queues and measurable observability.

## Required final response for each task
1. What changed, why, and specific files.
2. Security/privacy impact and new permissions/data flows.
3. Architecture/performance implications and migration/rollback strategy.
4. Exact commands/tests run and results; clearly state what was NOT tested.
5. Open risks and whether independent review is required.

## Key references
Read `docs/README.md` and the ten governing documents; use the PR checklist template in `docs/templates/PULL_REQUEST_TEMPLATE.md`.
