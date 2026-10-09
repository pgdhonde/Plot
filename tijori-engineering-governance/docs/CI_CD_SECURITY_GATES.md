# 09 — CI/CD, Release and Security Gates

## Branch and approval policy
Protect `main` and release branches: PR required, independent human reviewer, CODEOWNERS for crypto/auth/infra, all configured status checks required, no self-approval on high-risk change, no force pushes, GitHub environment approval for production. An AI-generated comment is not a valid independent approval.

## Required gates
1. Formatting, lint, type checking (backend and Flutter).
2. Unit + integration + negative security tests and build on supported platforms.
3. Secret detection (including history policy), dependency vulnerability audit, SAST, SBOM/provenance as infrastructure matures.
4. Container and IaC scanning if corresponding files exist.
5. Staging smoke/API negative tests; controlled DAST on an authorized isolated environment.
6. Migration/rollback rehearsal for DB, and crypto compatibility regression for envelope/key changes.
7. Signed/versioned release with reproducibility/provenance plan; canary/monitoring/rollback.

## Starter workflow cautions
`.github/workflows/quality-security.yml` is a **starter** that discovers common `backend/` or `server/` and `flutter/` or `app/` layouts. Review/adjust for your repo. Do not make missing paths silent pass in production: after adoption, replace conditional steps with mandatory path-specific jobs. Dependency vulnerability scanning needs lockfiles and a severity exception/remediation policy. Pin GitHub Actions to vetted immutable commits before production.

## Security findings process
Critical exploitable finding or failing critical policy test blocks deploy. High findings require security-owner written exception with expiry, mitigation and tracked ticket if not remediated. Medium and low need remediation SLAs. No disabling scanners to get green.

## Release evidence
Link PR/ADR, test report, vulnerability triage, privacy review, migration plan, artifact hash, approver and rollback playbook. Incident rollback must not compromise ciphertext/key schema compatibility.
