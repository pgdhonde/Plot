# ADR-008: Using Tijori in a web browser

- Status: Accepted by product owner (2026-10-25) — pending independent security review before a public web launch
- Risk: **HIGH RISK** (keys in the browser, code delivery)
- Date: 2026-10-25
- Owners: Tijori engineering
- Related: ADR-005, ADR-006, ADR-007

## Context

There is no web version of Tijori yet; signing in through a browser would
download encrypted records but could not open them. A browser is **less
trusted than an installed app**: its storage is easier to reach, other browser
extensions run alongside it, and **the website's code is downloaded from
Tijori's server every time it opens**.

## Decision

### 1. Unlocking a browser

Sign in (password + SMS/email code) → **"Unlock your data"** → **Link with my
phone** (QR, ADR-007) or **Use a backup code** (ADR-006). The browser creates
its device key with Web Crypto as **non-exportable** — usable, not copyable.

### 2. "Trust this browser?"

- **Yes — my own computer:** the device key stays in the browser's storage
  (non-exportable); the master key is **never stored**, only unlocked when
  needed; **unlocking needs the Tijori password**, as in the apps (ADR-009).
  Passkey or fingerprint unlock may be added later as an option. (Changed
  2026-10-25, product owner.)
- **No — a shared or office computer:** keys live **in memory only** and are
  forgotten when the tab closes; shown as **"Temporary"** in Your devices.
- Both: **auto-lock after 10 minutes** idle; **full sign-out after 12 hours**.

### 3. Protecting the website's code (from the first web release)

- Strict Content Security Policy: only Tijori's own code may run; no outside
  scripts.
- Subresource Integrity on every script file.
- Each release's fingerprint published in a public place outside our servers;
  reproducible builds so anyone can check.
- No ads, analytics or third-party scripts on the website.
- **Before a public web launch:** choose between our own "Tijori Verify"
  browser extension (adapted from Meta's open-source Code Verify) or a
  ready-made general checker (e.g. WEBCAT) if mature by then.

### 4. What the web does not do (by design)

- The most sensitive actions — making new backup codes, removing devices,
  changing keys — are **app-only**. The web shows: "For your safety, please do
  this in the Tijori app."
- No document scanning in the browser (the on-device reader is not available
  there). Files can still be attached; they are encrypted in the browser before
  upload.
- Help says: "The phone and desktop apps are the safest way to use Tijori. The
  website is for convenience."

### 5. Changes

- Flutter web build: check existing screens; replace or hide phone-only
  features (scanning, voice recording).
- Browser key storage module: Web Crypto non-exportable keys + IndexedDB;
  unlock with the Tijori password (ADR-009).
- Server: security headers; a publishing step for release fingerprints; web
  sessions marked as such.

## Threat model

| Attacker | Result |
|---|---|
| Someone using your browser after you leave | Auto-lock + Tijori password to reopen |
| Malware copying browser files | Device key not exportable; master key not stored |
| A shared computer later | Temporary mode leaves nothing behind |
| **Hacked Tijori server serving changed code** | **Reduced, not removed:** CSP, SRI, public fingerprints, verifier for users who install it; the apps remain safer |
| Malicious browser extension | Cannot fully prevent; most sensitive actions kept to the apps |

## Verification

- Keys non-exportable; nothing from Temporary mode remains after closing;
  auto-lock and sign-out timers; password unlock.
- No inline or third-party scripts allowed; integrity attributes present;
  release fingerprint matches the published one.
- Independent security review before a public web launch.

## Rollback

Web is separate from the apps; turning it off affects only browser users.
Removing a browser in Your devices cuts it off immediately.

## Decisions recorded (product owner, 2026-10-25)

1. Web: auto-lock after 10 minutes idle; full sign-out after 12 hours.
2. Most sensitive actions (new backup codes, removing devices, changing keys)
   are app-only.
3. Verifier choice (own extension vs ready-made checker) decided later, before
   a public web launch.
