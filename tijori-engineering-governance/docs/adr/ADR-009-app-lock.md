# ADR-009: App lock with the Tijori password

- Status: Accepted by product owner (2026-10-25) — pending independent security review before merge
- Risk: **HIGH RISK** (access to keys on the device); works with ADR-005 F3
- Date: 2026-10-25
- Owners: Tijori engineering
- Related: ADR-005, ADR-006, ADR-007, ADR-008

## Context

There is no app lock: anyone with an unlocked phone can open Tijori. The
product owner has decided: **password only, no fingerprint for now**, and **the
password must not seal the keys**, so a password reset never locks users out
(ADR-005 F3).

## Decision

### 1. When Tijori asks for the password (user's choice)

Three independent settings in More → Security → Password checks, offered at
setup (recommended: all on) and changeable later. Turning any off needs the
password.

- **Ask when opening Tijori** (app lock): on opening, after the chosen time in
  the background (Immediately / 1 / 5 / 15 min; default 5), and after the
  screen turns off.
- **Ask before showing a hidden number.**
- **Ask before deleting a record.**

**Always asked**, whatever the settings: showing or making backup codes,
linking or removing devices, deleting the account, and changing these
settings.

"App lock on" counts towards the Protected readiness pillar.

### 2. How unlocking works

- The user types their **Tijori password**; the app **checks it with Tijori's
  server** (the same check as signing in, over the encrypted connection).
- When correct, the app unwraps the root key from the device's locked copy
  (ADR-005 F3) and opens.
- **5 wrong attempts** → full sign-in again (password + SMS/email code).
- **No internet:** "You're offline. Connect to unlock Tijori." (Records cannot
  load offline anyway.)

### 3. What locking does

- Decrypted details and the root key are **cleared from memory**; reopened
  after unlock.
- **App switcher:** blank preview.
- **Screenshots** blocked **only** on screens showing backup codes or a
  revealed (unmasked) number; allowed elsewhere because families screenshot
  reminders and summaries to share.

### 4. Password changes and resets

- **Change** (old password known): other devices simply use the new password
  next time.
- **Reset** (forgotten; later feature): email + SMS codes, new password, all
  devices signed out. Signing in again **opens everything as before — no backup
  code needed** — because keys never depended on the password.

### 5. Settings

See §1 (More → Security → Password checks).

### 6. Google / Apple sign-in (if added later)

Those users have no Tijori password: they unlock by signing in with
Google/Apple again, or with a short Tijori PIN checked on the device — to be
decided with the Google sign-in note.

### 7. Dependencies

None new. `local_auth` stays unused.

### 8. Implementation notes (2026-10-26)

Settings are under More → Password checks. After one correct password, hidden
numbers show without asking again until the next lock. Locking closes open
screens (unsaved edits are lost) so no decrypted details stay in memory.
Windows locks on the timer and when the Windows session locks; iOS cannot
block screenshots, so it hides content during recording and warns after a
screenshot. The remote switch-off is not built yet; until then, rollback is an
app update or the user's own setting.

## Threat model

| Attacker | Result |
|---|---|
| Someone picks up your unlocked phone | Tijori asks for your password |
| Someone guessing your password on your phone | 5 tries, then full sign-in with SMS/email code; server rate-limits too |
| Phone stolen, storage copied | Platform secure storage cannot be read off the phone |
| Shoulder-surfing in recent apps | Blank preview |
| **Malware / rooted phone bypassing the lock screen** | **Could use the keys — accepted risk (ADR-005 F3)**; fingerprint/PIN binding or rooted-phone detection may come later |
| User forgets the password | Reset and sign in again; no data lost |

## Verification

- Lock on open, after the timeout and on screen off; password asked before
  each sensitive action.
- Wrong-password limit and server rate limit; offline message.
- Memory cleared on lock (root key and decrypted values); blank app-switcher
  preview; screenshots blocked only where stated.
- Password change and reset do not affect access to data.
- Independent security review.

## Rollback

App lock can be switched off by a remote setting; it does not change how keys
or data are stored.

## Decisions recorded (product owner, 2026-10-25)

1. App lock uses the Tijori password; no fingerprint for now.
2. Lock after 5 minutes in the background by default.
3. The password does not seal the keys (ADR-005 F3).
4. Screenshots blocked only on backup-code and revealed-number screens.
5. App lock, hidden-number check and delete-record check are each optional
   (recommended on); backup codes, devices, account deletion and settings
   changes always ask.
