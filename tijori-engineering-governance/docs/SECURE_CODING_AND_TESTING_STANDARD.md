# 08 — Secure Coding and Testing Standard

## All changes
Small focused PRs, type hints/static analysis, formatting/linting, unit tests, integration/contract tests, deterministic fixtures, reviewed dependencies, documented API/database changes. No silent catch-and-ignore, debug authentication bypass, insecure defaults, hard-coded credentials or disabled TLS checks.

## Backend checklist
Request validation, injection-safe parameterization, SSRF restrictions, secure serialization, outbound timeouts, idempotent jobs, secrets manager, no plaintext logging, scoped DB access, authorization on list/read/write/export/share, audit events and negative tests.

## Flutter checklist
Sensitive data only as long as needed in memory, secure OS storage appropriately verified, lock-screen/screenshot/clipboard/keyboard exposures threat-modelled, deep-link and Android App Link/iOS Universal Link validation, OS backups controlled, no keys/token/PII in crash analytics, TLS validation, local DB encrypted if containing sensitive information. Review platform-specific behavior for Windows before declaring it equivalent.

## Required test layers
1. Unit: domain policies, validation, state, crypto envelope serialization.
2. Integration: PostgreSQL schema and persistence, real authorization enforcement, storage/queue adapters.
3. Contract: OpenAPI compatibility, old client app versions, failure shapes.
4. Security negatives: IDOR/BOLA, tenant swap, privilege escalation, token replay, key substitution, expired/revoked permissions, tampered ciphertext, wrong AAD and malicious uploads.
5. End-to-end: signup, invite, sync, recovery, lost device, inactivity approval, export/deletion.
6. Nonfunctional: load, soak, backup restore, fault injection and mobile memory/performance.

## Tool coverage
Candidate tools: Ruff, mypy, pytest, Bandit, pip-audit, Semgrep/CodeQL, Gitleaks, Trivy, OWASP ZAP (authorized staging only), MobSF (controlled build), Dependabot/Renovate, `flutter analyze`, `flutter test`. Tools complement manual review and independent pentesting, never replace them.

## Evidence
PR must state commands actually executed, outcomes, coverage changed, untested paths, known security findings, risk owner and remediation ETA. Never manufacture passing test claims.
