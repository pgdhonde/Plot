# ADR-012: Forgot password

- Status: Accepted by product owner (2026-10-31) — pending independent security review
- Risk: **HIGH RISK** (account sign-in)
- Date: 2026-10-31
- Owners: Tijori engineering
- Related: ADR-005 F3 (keys kept on each device), ADR-006 (backup codes),
  ADR-007 (devices), ADR-009 (app lock)

## Context

Users who forget their password had no way back into their account. In
Tijori the password **signs in and confirms sensitive actions**; it **never
unlocks encrypted data**. Each device keeps its own keys, and a new device
gets them only by QR linking or a backup code. So a reset can't lose data,
but it must be well protected, because account details (names, family
members, record titles) are not encrypted.

## Decision

1. **"Forgot password?" on the sign-in screen.** The user enters their email
   and gets a **6-digit code by email**. While SMS is on, accounts with a
   verified mobile also need an **SMS code**. (Decision 1a.)
2. **The same answer for every email**, whether or not it has an account, so
   the screen can't reveal who uses Tijori.
3. **Codes:** expire in 10 minutes, allow 5 tries, and work **once**.
   Requests are limited per email and per visitor address, with a 30-second
   wait before resending.
4. **After the reset:** the user is signed in on that device. **Every other
   device and browser is signed out** (decision 2a) and asked to sign in
   again; their keys stay, so their data opens as before. Failed-login
   lockouts are cleared.
5. **Alerts:** an email and a push notification say the password was changed.
6. **No "change password while signed in"** for now (product owner decision).

## Design

- **No new table.** Starting a reset returns a short-lived, server-signed
  reset ticket containing keyed hashes of the code(s) and of the current
  password. The ticket stops working once the password changes, so it can
  only be used once.
- **One new column**, `users.password_changed_at`, added automatically at
  start-up. Sign-in tokens carry a millisecond issue time; any token issued
  before the change is refused.

## Threat model

| Attacker | Result |
|---|---|
| Has the user's email inbox | Can reset the password and sign in, and sees unencrypted account details. **Can't read encrypted records** without linking a device or a backup code. The user gets an email and push alert; their other devices are signed out. |
| Guesses codes | 5 tries per code, 10-minute expiry, request limits |
| Probes which emails have accounts | The same answer for every email |
| Reuses an old reset email | The code is single-use and dies once the password changes |

## Verification

`backend/tests/test_password_reset.py` and `mobile/test/forgot_password_test.dart`:
right code, wrong or expired code, limits on tries and resends, single use,
unknown emails, the SMS code, other devices signed out, lockouts cleared.

## Rollback

Revert the change. The added column is harmless if left in place.
