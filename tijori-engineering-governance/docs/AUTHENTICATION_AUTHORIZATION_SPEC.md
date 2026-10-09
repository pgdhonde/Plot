# 04 — Authentication and Authorization

## Principles
Separate identity authentication from record/family authorization and from possession of decryption keys. Backend always authorizes; ciphertext cannot be used as an excuse to skip access-control checks.

## Identity and sessions
- Email/mobile OTP is proof of channel control, not inherently strong identity proof. OTP: cryptographically random, short expiry, single use, attempt throttling, no logs, anti-enumeration and abuse controls.
- Passwords: modern memory-hard password hashing (e.g., Argon2id when available), server-managed parameters; never plaintext or reversible encryption. If using identity provider, document responsibility split.
- Access tokens: short TTL, validate issuer/audience/signature/algorithm/expiry; refresh tokens rotated and revoked on reuse; secure platform storage; logout/device revocation behavior specified.
- Sensitive actions (new device/key, family admin promotion, bulk export, recovery) need step-up verification and notifications.

## Core authorization model
Subjects=user identities (with verified sessions). Objects=family, membership, category, record, file, invitation, key envelope, audit event. Actions=create/read/update/delete/share/export/admin. Policy = authenticated identity AND active membership AND applicable role/grant AND object scope AND contextual constraints. Permissions must be explicit and default-deny.

## API requirements
- Never accept client-provided role, owner_id or family_id as proof of authority.
- Query lists and individual IDs through common policy/service, consistently apply ownership scope, including download URLs, previews, audit exports and background tasks.
- Verify invitation token, intended recipient and target family; single-use redemption, expiry and safe replay behavior; avoid tokens in third-party analytics or referrer logs.
- For revocation: atomically update grant/membership, invalidate server access/signed links, consider future DEK rotation and previously downloaded ciphertext disclosure.
- Admin/support access is constrained, logged, reviewed and must not grant plaintext decryption.

## Must-have adversarial tests
User A reads/edits User B; different family; guessed sequential ID; invalid JWT; forged role; ID substitution in nested APIs; removed user; expired/replayed invite; signed URL replay/expiry; admin cross-tenant misuse; member-created privilege escalation; key envelope cross-recipient swap. Cover bulk list/filter APIs, not only individual GET.
