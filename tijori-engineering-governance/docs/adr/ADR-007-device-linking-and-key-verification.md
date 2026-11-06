# ADR-007: Linking devices, "Your devices", and confirming family members

- Status: Accepted by product owner (2026-10-25) — pending independent cryptographic review before merge
- Risk: **HIGH RISK** (keys, devices, sessions, sharing)
- Date: 2026-10-25
- Owners: Tijori engineering
- Related: ADR-005 (local keys, pinned keys, envelope v2), ADR-006 (recovery); web note (next)

## Context

Keys live only on the signup device: a second phone, desktop or browser sees
record names but cannot open details. The server can enrol a device, but there
is no linking flow, no device list and no way to remove a device. "Revoke
device" only marks a status — the device **stays signed in** and its locked
copy of the master key (URK) is not deleted. Recipients' public keys come from
the server unverified.

## Decision

### 1. Link a device with a QR code

1. **New device** (signed in) → "Unlock your data" → **Link with my phone**. It
   creates its device key (kept in platform secure storage, ADR-005), asks the
   server for a short-lived **link session** (5 minutes) and shows a **QR
   code**: link session ID + device public key.
2. **Trusted device** → More → **Link a device** → scans the QR code.
3. **Both screens show the same 6-digit code**, computed from both devices'
   keys; the user confirms they match. This stops a dishonest server from
   swapping in its own device key.
4. The trusted device **locks a copy of the URK** for the new device
   (ephemeral X25519 → HKDF → AES-256-GCM, bound to the device ID and link
   session — envelope v2) and sends it through the server.
5. The new device unlocks it, then the account key. Alert on all devices and by
   email: "New device linked: Chrome on Windows".
6. No trusted device nearby: use a backup code (ADR-006).

### 2. "Your devices" (More → Security → Your devices)

- List: name, type, where linked, last used, "This device".
- **Remove** (from any trusted device): the server marks the device removed,
  **deletes its locked URK copy**, **signs it out** (login tokens now record
  their device, so they stop working) and alerts the user.
- Limit: **5 devices** per account. Devices unused for 180 days are flagged
  "Still yours?".
- If a lost device was unlocked when lost, removing it cannot erase what may
  already have been copied from it; a later **"Change all my keys"** action
  (not built now) covers that case.

### 3. Signed device list

- Each account gets a **signing key** (Ed25519), created on the device; the
  private half is protected like the account key; the public half is published
  once in the crypto profile and never changes.
- Every link or removal is **signed** by a trusted device. Apps check these
  signatures when showing Your devices and before trusting a device, so a
  dishonest server cannot silently add, hide or re-add a device.
- Existing users: the signing key is created on the next app start after the
  update.

### 4. Confirming family members ("Confirm it's really Asha")

Builds on the pinned keys from ADR-005. Technically a safety code computed from
both account keys; **presented to users in plain words, never as "keys"**.

**Name:** "Confirm it's really Asha" — "So what you share reaches only her
phone."

**When it is asked** (not hidden in settings):
- The **first time** the user shares something important with that person:
  "Before you share your Will with Asha — take 30 seconds to confirm it's
  really Asha's phone." Buttons: **Confirm now** / Share anyway.
- During **family setup**, as a readiness step: "Confirm your family (1 of 3
  done) — best done together: scan each other's phones."
- When the person's **phone changes** (new phone, reinstall, recovery): "Asha's
  phone has changed — confirm again before sharing anything new."
- The other person gets a notification: "Prashant wants to confirm it's really
  you — open Tijori to check together."

**How it is checked:**
- **Together in person:** "Scan each other's phone" (like scanning a payment
  QR); the app compares and shows "It's really Asha".
- **On a call:** both phones show the same **4 pictures or simple words**
  (e.g. 🐘 🌻 🚲 🍋 — elephant · sunflower · bicycle · lemon), read aloud;
  **Yes, they match** / No, they're different. Word lists also in Hindi and
  Marathi.
- Never compared through a Tijori message (that goes through the server being
  checked).

**Results:**
- Match → "Confirmed — it's really Asha"; badge "Confirmed in person · 25 Oct"
  next to her name; tapping explains what it means.
- No match → "Don't share yet — the pictures should be the same. This can happen
  if one of you just changed phones. Try again together; if they still differ,
  contact Tijori support." Sharing with her pauses.

**In People:** "Asha — Confirmed" / "Rohan — Not confirmed yet · Confirm (30
sec)". "Family confirmed" counts towards the Protected readiness pillar.

**Never block, always nudge:** sharing works before confirming (recommended,
not required). The only hard stop: when a confirmed person's phone changes,
sharing with them pauses until confirmed again.

**Update 2026-11-05: switched off for now (product owner).**
The confirm step is turned off in the app with the `confirmPeopleEnabled`
switch (`mobile/lib/core/features.dart`). The product owner plans to bring it
back later. While it is off:
- The app no longer shows the "Confirm it's really …" section, the "Not
  confirmed yet" status, the prompt before the first share, or the Readiness
  "family confirmed" check. People on Tijori show as "On Tijori".
- **Key pinning stays on.** The phone still remembers each person's key on
  first sight. If the server later returns a different key, sharing with that
  person pauses, the warning banner shows, and the confirm screen is the way to
  clear it.
- **Accepted risk:** a key substituted **before** the first share is not
  detected, because there is no earlier key to compare against. This is the
  case the confirm step exists to cover.
- Confirmations already made are kept on the device and apply again when the
  switch is turned back on. The server is unchanged.
- Private notes on a person's page are hidden too (`privateNotesEnabled`).
  Saved notes stay stored, encrypted.

To restore: set both switches to `true` and remove the skip on the original
confirm tests.

### 5. Server changes

- Link-session endpoints: create, claim (upload the locked copy), complete (new
  device polls), expire after 5 minutes.
- Device list and remove, with signatures stored.
- Tokens carry the device ID; refresh refused for removed devices; short-lived
  access tokens.
- Additive, reversible migrations: link sessions, device signatures, account
  signing key, token device ID.
- Rate limits on link attempts; everything audit-logged.

## Threat model

| Attacker | Result |
|---|---|
| Dishonest server swaps the new device's key | 6-digit codes don't match → user stops |
| Server silently adds a device | No valid signature → not trusted; flagged in Your devices |
| Stolen login token tries to link a device | Needs a trusted device to approve, or backup code + SMS code (ADR-006) |
| Lost phone, still locked | Remove → signed out, copy deleted; platform secure storage + app lock protect what is on it |
| Lost phone, was unlocked | Remove, then "Change all my keys" (future) |
| Server swaps a family member's key | Pinned key changes → warning, sharing paused; confirming catches it |

## Not covered here

Web-specific storage and code integrity; app lock UI; "Change all my keys".

## Verification

- Link flow: mismatched codes abort; expired session fails; copy opens only on
  the target device.
- Remove: tokens rejected immediately; copy deleted; alert sent; signatures
  checked. A device without a valid signature is not trusted.
- Confirming: QR scan and pictures/words match on both sides; a key change
  removes the badge and pauses sharing; "Share anyway" works before first
  confirmation.
- Independent crypto review of the link protocol, code derivation and
  signatures.

## Rollback

New endpoints and tables are additive. Turning off linking leaves single-device
accounts as today. Tokens without a device ID stay accepted until they expire.

## Decisions recorded (product owner, 2026-10-25)

1. Add the account signing key (signed device list, confirmations).
2. Up to 5 devices per account.
3. Confirming family members: plain-language design above — asked on first
   important share, during family setup and when a phone changes; optional
   ("Share anyway") except that sharing pauses after a confirmed person's phone
   changes.
