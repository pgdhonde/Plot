# ADR-005: Fixes from the crypto audit — key substitution, envelope authentication, local root key

- Status: Accepted by product owner (2026-10-25) — pending independent cryptographic review before merge
- Risk: **HIGH RISK** (keys, crypto, sharing)
- Date: 2026-10-25
- Owners: Tijori engineering
- Related: `ZERO_KNOWLEDGE_CRYPTO_SPEC.md`, `AUTHENTICATION_AUTHORIZATION_SPEC.md`, ADR-001, ADR-003; follow-up notes on recovery, device linking, web and app lock

## Context

A code audit (2026-10-24) found three problems that weaken the zero-knowledge
model. Files and record values are encrypted correctly, but:

| # | Finding | Evidence | Severity |
|---|---|---|---|
| F1 | Any logged-in session can register a new active public key via `POST /keys`. Sharing and task assignment use the **highest-version active key**, so a stolen login token lets an attacker receive everything shared with the victim afterwards. | `backend/app/api/auth.py` `register_key`; `sharing.py` / `activities.py` `_active_key` | High |
| F2 | Unwrapping trusts the sender public key **embedded in the envelope** and ignores the expected sender; no associated data, so encrypted values and files are not bound to their record or field. A malicious server can **forge or swap** values (not read them). | `mobile/lib/core/crypto_service.dart` `_unwrapDek`, `encryptBytes` | High |
| F3 | The master key (URK) and device private key are kept **raw** in secure storage, so the device-wrapped URK adds no local protection; anyone who can read the app's storage gets the whole account. | `mobile/lib/state/app_state.dart` (signup step 8), `secure_store.dart` | Medium |
| F5 | DEK wrapping uses static–static X25519 with a fixed HKDF salt: no forward secrecy, one wrapping key per sender–recipient pair. | `_wrapDek`, `_deriveLegacyDekWrapKey` | Low — deferred |

## Threat model

| Attacker | Today | After this ADR |
|---|---|---|
| Stolen login token | Can swap in own key and read future shares (F1) | Cannot change keys; key changes need re-auth and alert the user |
| Malicious / hacked server | Cannot read data, but can forge or swap values (F2) | Forged or moved values are rejected on the device |
| Database breach | Ciphertext only | Same |
| Malware / forensics on an unlocked or rooted phone | Reads raw URK → whole account (F3) | Key sealed by a hardware key; cannot be copied off the phone (malware running inside the app could still use it) |
| Stolen unlocked phone | App opens freely | App lock with the Tijori password (ADR-009) |

## Decision

### F1 — No silent key changes

1. **Retire `POST /keys`** (the app no longer uses it): respond `410 Gone`.
   Tests that use it move to `/crypto/setup`.
2. **Recipient keys come only from the one-time crypto profile**
   (`AccountCryptoProfile`, already immutable — setup returns 409 if one
   exists). `_active_key` in sharing/activities reads from there.
3. **Future key rotation** gets its own endpoint requiring recent
   re-authentication, sends an email + push alert ("Your encryption key was
   changed") and is audit-logged. Not built now.
4. Verifying contacts' keys (safety codes, signed device list) is covered by
   the device-linking note.

### F2 — Authenticated, bound envelopes (envelope v2)

1. **Check the sender:** unwrapping fails unless the embedded sender key
   equals the **expected** one — the user's own account key for their
   records, the record owner's account key for shared records.
2. **Pin keys:** the first time the app sees a contact's or owner's public
   key it remembers it; a later change is shown as a warning, not trusted
   silently.
3. **Bind every value to its place** with AES-GCM associated data, e.g.
   `tijori-v2|rec:<recordId>|fld:<fieldKey>` or
   `|att:<attachmentId>|part:<name|content>`, for both content and key wrap.
4. **IDs known in advance:** the client generates record and attachment IDs
   (UUIDv4) so they can be bound at encryption time; the server accepts them
   and rejects duplicates.
5. **Versioned:** new writes use v2; v1 values still open (no associated
   data) and are upgraded to v2 when next edited. v1 stays readable until a
   separate cleanup.

**F2 implementation notes (2026-10-27):** Envelope v2 as above; R4
envelope_version 3. Expected writers: own values → own key; shared records →
owner's remembered key; tasks/evidence → me, owner or assignee; files →
uploader only. Family members' keys are remembered per account on first sight;
a change hides their items, blocks sharing with them, and shows a warning
(ADR-007 adds the in-person check). Vendor deliveries are opened as unverified
and re-saved as the user's own v2 record on accept; the server no longer copies
them. Limits: v1 downgrade until the cleanup; family membership and assignment
are server-controlled until ADR-007. Records accepted from vendor deliveries
before F2 are not rescued (product owner, 2026-10-27; test data only).

### F3 — Local keys (revised 2026-10-25, product owner)

1. **Platform secure storage stays** (Android Keystore, iOS Keychain, Windows
   data protection via `flutter_secure_storage`). Its keys cannot be exported,
   so a copy of the phone's storage is useless. No custom native module.
2. **The raw URK is no longer stored.** Only the device private key is kept.
   The URK is unwrapped from the device-locked copy when the app unlocks, held
   in memory only while unlocked, and cleared on lock. Migration: on first
   start after the update, check the device copy opens, then delete the stored
   raw URK; on any failure keep it and retry next start.
3. **No user secret seals the keys,** so a password change or reset never
   affects access. The app lock (ADR-009) protects against someone opening the
   app.
4. **Accepted risk:** malware or a rooted/jailbroken device running inside the
   app could use the keys. Fingerprint or device-PIN binding, and rooted-device
   detection, may be added later to reduce this.
5. **No new dependency.**

Earlier drafts of F3 (hardware sealing bound to fingerprint/PIN, then to the
Tijori password) were dropped: binding to the password would lock users out
after a password reset, and sealing without a user secret is what platform
secure storage already provides.

### F5 — Deferred

Moving DEK wrapping to HPKE (RFC 9180, ephemeral key per wrap) is a later
envelope v3. No change now.

## Consequences

- Data already saved stays readable; nothing has to be re-encrypted up front.
- Users enter their Tijori password when opening Tijori (app lock, ADR-009).
- Slightly more work per save (associated data) — negligible.

## Verification

- Backend: `/keys` returns 410; recipient-key lookups ignore any `UserKey`
  added after setup; key-change attempts are audited.
- App: a value moved to another field/record fails to open; an envelope with
  a foreign sender key is rejected; v1 values still open; the URK is never
  found raw in secure storage after migration; migration recovers from failure
  part-way; the URK is cleared from memory on lock.
- **Independent cryptographic review** of the v2 envelope and the local key
  handling before release.

## Rollback

- F1: restore the endpoint; nothing is stored differently.
- F2: v1 reading never goes away, so turning off v2 writes is safe. v2 values
  written meanwhile are readable only by the new app version — **no app
  rollback once v2 data is written**; ship v2 reading one release before v2
  writing.
- F3: keep the old storage path until the migration is proven in the field.

## Decisions recorded (product owner, 2026-10-25)

1. F1: retire `/keys` completely.
2. F2: the app creates record and attachment IDs.
3. F3: keep platform secure storage; stop storing the raw URK; no password
   sealing (avoids lock-out after a password reset); no new dependency.
