# ADR-006: Account recovery — Emergency Kit with backup codes

- Status: Accepted by product owner (2026-10-25) — pending independent cryptographic review before merge
- Risk: **HIGH RISK** (keys, recovery)
- Date: 2026-10-25
- Owners: Tijori engineering
- Related: ADR-005; device-linking note (next); later: family recovery

## Context

At signup the app creates a Recovery Key and uploads the recovery package (the
master key, URK, locked with it). But the Recovery Key is **never shown to the
user** and there is **no recovery screen**: the server endpoints
(`GET /crypto/recovery`, `POST /crypto/devices/enroll`) exist, the app does not
use them. **No user can recover today**; losing the only device loses the data.

## Decision

### 1. Backup codes instead of one long key

- At signup the device creates **10 one-time backup codes**, 20 characters
  each (about 100 bits), e.g. `K7QF-2M9D-XR4T-8BHW-3NPA` — long enough that a
  stolen database cannot be guessed offline.
- **Each code locks its own copy of the URK** (HKDF → AES-256-GCM). Any one
  code restores the account; **a used code stops working** (its copy is
  deleted).
- The server never sees a code. Per code it stores only a one-way lookup ID
  derived from the code (HKDF) and that code's locked copy.

### 2. The Emergency Kit screen at signup

Shown right after the account is created: the 10 codes, **Download Emergency
Kit (PDF)** (created on the device; the temporary file is deleted after saving),
**Print**, **Save to password manager / Google / iCloud**, **Copy** (with a
clipboard warning). Then a check: "Type the last 4 characters of code 3".

- The user **may skip once**, with a clear warning; a banner stays on Home
  until the kit is saved.
- Optionally the user notes *where* they kept it ("Bank locker"); stored on the
  device only.

### 3. Managing codes later (More → Security → Recovery)

- "8 of 10 codes left"; yearly reminder "Do you still have your Emergency Kit?"
- **Make new codes** (app must be unlocked): 10 new codes, their locked copies
  uploaded, **all old ones deleted**.
- At 3 or fewer codes left, the app asks the user to make new ones.

### 4. Recovering on a new device

1. Sign in (password).
2. "This device can't open your data" → **Use a backup code**.
3. **SMS or email code** to the verified mobile/email — proves identity; never
   unlocks data on its own.
4. Enter a **backup code** → the device downloads that code's locked copy →
   unlocks the URK, then the account key — **all on the device**.
5. **Make this device trusted**: new device key, kept in platform secure
   storage (ADR-005), enrolled with the server.
6. The backup code is marked used and its copy deleted. Other devices and the
   email get an alert: "Your account was recovered on a new device".

**Addendum (2026-10-26):** The "account recovered" alert is sent when a
backup code's locked copy is handed out (`/recovery/package`), not when the
device registers. A device that stops after opening the copy already has the
root key. Device registration records the recovery in the audit log only.

### 5. Existing users

On first start after the update, users whose keys are still on their device
are asked to **create their Emergency Kit**; the old, never-shown recovery
package is replaced.

### 6. Server changes

- Recovery packages: one row per code (lookup ID, locked copy, used-at) instead
  of one per user. Additive, reversible migration.
- Endpoints: replace the code set (needs recent sign-in); start recovery
  (password + SMS/email code → short-lived recovery token); fetch one code's
  package (needs the token); device enrolment marks the code used.
- Limits: 5 code attempts per hour, lock after 10 per day; every step
  audit-logged; alerts sent.

## Threat model

| Attacker has… | Result |
|---|---|
| A backup code only | Blocked — also needs the password and the SMS/email code |
| Password + SIM swap | Blocked — still needs a backup code |
| Backup code + password + SIM swap | Gets in; alerts go to email and other devices — users must keep the kit safe |
| Stolen database | Codes (~100 bits) are never stored; locked copies cannot be opened |
| Dishonest server | Cannot open copies without a code; could deny service, not read data |

### 7. Known bug to retire

The current `recoveryKeyToString` / `recoveryKeyFromString`
(`mobile/lib/core/crypto_service.dart`) uses `-` both as a separator and as a
key character (base64url), so about half of keys cannot be read back (found by
the key-leak test, 2026-10-25). The old recovery key must not be shown to
users. Backup codes use a separator-safe format and are covered by a
round-trip test (show the code → type it back → unlock).

## Not covered here

Linking a second device by QR, recovery through family, web specifics.

## Verification

- App: codes restore the account; used codes fail; "make new codes" kills old
  ones; PDF temp file deleted; skip → banner shown.
- Backend: rate limits; recovery token required and short-lived; package
  deleted after enrolment; alerts sent; audit events.
- Independent crypto review of the code derivation and package format.

## Rollback

New tables/endpoints are additive. Disabling the screens leaves accounts as
today. Users who already made kits keep valid packages.

## Decisions recorded (product owner, 2026-10-25)

1. 10 backup codes only (no separate long Recovery Key).
2. Users may skip the kit once at signup; a banner stays until it is saved.
3. Recovery requires password + SMS/email code + backup code.
