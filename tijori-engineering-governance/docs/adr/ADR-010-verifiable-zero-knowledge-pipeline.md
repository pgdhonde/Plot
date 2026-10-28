# ADR-010: Verifiable zero-knowledge — release and transparency pipeline

- Status: Accepted by product owner (2026-10-25)
- Risk: **HIGH RISK** (release process, signing keys, crypto code)
- Date: 2026-10-25
- Owners: Tijori engineering
- Related: ADR-005 to ADR-009; `.github/workflows/*`, `codemagic.yaml`

## Context

The zero-knowledge model (ADR-005 to 009) means **Tijori's servers cannot
decrypt user data**. The remaining way Tijori could ever obtain keys is by
**shipping app or website code that steals them** from users' devices —
through an insider, a hacked build system, or legal pressure. Today users
cannot see this; the promise rests on trust.

**Exists:** backend CI (ruff, pytest, pip-audit, Trivy), mobile CI (flutter
analyze/test), security CI (gitleaks, CodeQL), Dependabot, a PR template,
Codemagic iOS builds to TestFlight.
**Does not exist:** CODEOWNERS / two-person rule, key-leak tests, build
provenance, a public release log, published audits.

## Goal

Make it **impossible for Tijori to weaken zero-knowledge secretly or
single-handedly**: any such change must pass several people and automatic
guards, and would be visible to outside watchers.

## Decision

### Phase 1 — Now (inside the repo)

1. **Two-person rule:** a `CODEOWNERS` file makes the security owner a required
   reviewer for crypto, keys, auth, sharing, recovery, release workflows and
   governance docs. Branch protection: at least 2 approvals (one a code owner),
   CI must pass, no direct pushes, no force-push, admins included.
2. **Signed commits** required on protected branches.
3. **"Keys never leave the device" tests** (mobile CI): a test HTTP client
   records every request during signup, sharing, file upload, recovery and
   linking; the build **fails** if any private key, root key, item key or
   backup code appears in any request, log line or notification text.
4. **Code-scanning rules** (Semgrep or CodeQL custom queries) failing the build
   on: logging/printing key variables; network or file calls inside
   `crypto_service.dart`; new uses of key material outside approved files; any
   envelope-format change without a version bump.
5. **Supply chain:** pin GitHub Actions to exact commit SHAs (currently tags
   like `@v4`); pin app and server dependencies exactly; new dependencies need
   code-owner approval; generate an SBOM on each build.
5a. **Build-time downloads (2026-10-27).** The `printing` plugin downloads a
   prebuilt PDFium during the Windows build and does not check it. We pin it
   to `chromium/5200` and check every extracted file against hashes kept in the
   repo (`mobile/windows/pdfium/pdfium-win-<arch>.sha256`). The check runs
   before the plugin uses anything from the download, and any missing, changed
   or extra file stops the build. That release publishes no checksum, so the
   hashes are trust-on-first-use: archive sha256 `8e900c3e…a8d2` (x64) and
   `0fe0eddf…add8` (arm64), with sizes matching GitHub's listing. A second
   person should confirm them from their own download. Updating the pin:
   `mobile/tool/pin_pdfium.py`, reviewed like a dependency change. Any other
   package that downloads during a build gets the same treatment.

### Phase 2 — Before public launch

6. **Signed build provenance:** release builds run only in CI (GitHub Actions /
   Codemagic) and produce a signed record of source commit → artifact hash,
   recorded in the public Sigstore log (SLSA Build Level 3 target).
7. **Public release log (binary transparency):** the hash of every released
   Android, iOS, Windows and web artifact is published to an append-only public
   log and on a public "Releases" page; the app shows its own build hash in
   About → Verify this app.
8. **Release signing keys** in an HSM or cloud KMS with **two-person approval**
   to sign a release; no signing on personal machines.
9. **Independent crypto/security audit** of ADR-005 to 009 before launch,
   report published; re-audit yearly and after major crypto changes.
10. **Release checklist:** recorded security sign-off for any release touching
    crypto, auth, sharing or recovery.

### Phase 3 — After launch (business decisions)

11. Open-source the client crypto code (at least `crypto_service.dart` and the
    key/recovery flows), or the whole app.
12. Reproducible Android builds; Android code transparency for Play bundles.
13. Bug bounty for key-extraction and decryption findings.
14. Transparency report: legal/government requests received and what could be
    provided (no keys).

## What it protects against

| Threat | Protection |
|---|---|
| One insider adds key-stealing code | Code owners + 2 approvals + key-leak tests + scanning rules |
| Hacked CI / build machine | Signed provenance; only CI builds signed; hash mismatches visible |
| Secret version shipped to some users | Public release log; watchers compare hashes |
| Malicious dependency | Pinned versions, approval for new ones, SBOM, Dependabot, pip-audit |
| Legal pressure to ship a backdoor | Needs several people; shows in public logs and audits; transparency report |
| Stolen signing key | HSM/KMS, two-person release approval |

## Limits (stated openly)

- Apple re-signs iOS apps, so independent byte-for-byte verification is limited
  on iOS; provenance and audits cover it instead.
- Most users will not verify themselves; protection comes from auditors,
  researchers and watchers.
- The web remains less verifiable than the apps (ADR-008).
- Phase 3 involves business trade-offs.

## Verification

- Phase 1: a test PR that logs a key fails CI; a PR touching crypto without a
  code-owner approval cannot merge; Actions pinned by SHA.
- Phase 2: every release has a provenance record and a published hash; the
  in-app build hash matches the published one; a release cannot be signed by
  one person.
- Audit report published.

## Rollback

Process/CI changes can be relaxed by repo admins, **but any relaxation of
Phase 1 rules is itself a code-owner-reviewed change and is logged.**

## Decisions recorded (product owner, 2026-10-25)

1. Security owner (required second reviewer, not the code's author): **open —
   to be named by the product owner** before Phase 1 branch protection is
   switched on.
2. Phase 3 open-sourcing: left as a later business decision.
3. Phase 1 approved to start; each change is shown to the product owner before
   it is made.
