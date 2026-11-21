# ADR-016: Android platform hardening
Status: Accepted | Date: 2026-11-19 | Owners: Pournima | Reviewers: Pournima (product owner)

## Context and security/data boundaries
A MobSF static scan of build 11 (19 Nov 2026) flagged support for Android 7+,
which no longer receives security updates, and Android backup left on. A
manual review also found that Tijori could show over the phone's lock screen
whenever it was open: `showWhenLocked` was set on the main activity, added
for alarm reminders.

## Options evaluated (including no change)
1. No change: accept the risks.
2. Raise the minimum to Android 8 (API 26) as a middle ground.
3. Raise the minimum to Android 10 (API 29), switch off Android backup and
   limit lock-screen display to reminders. **Chosen.**

## Decision and rationale
1. **Minimum Android 10 (API 29).** Older versions get no security patches.
   People on older phones can no longer install or update Tijori; their data
   stays safe and opens on a newer phone (device linking or a backup code).
2. **No Android backup.** `allowBackup="false"`, `fullBackupContent="false"`
   and data-extraction rules that exclude all files from cloud backup and
   device-to-device transfer. Data moves to a new phone only through Tijori
   (device linking or a backup code).
3. **Over the lock screen only for reminders.** Tijori may show over the lock
   screen and turn the screen on only when opened by a reminder notification
   (`SELECT_NOTIFICATION` intent from flutter_local_notifications). This is
   switched off as soon as Tijori leaves the screen.

Also noted from the scan (no change): the "AES-CBC", SHA-1, raw-SQL, SMS and
exported-receiver findings are in third-party libraries, not Tijori's
encryption (AES-GCM). The Firebase API key is public by design and is to be
restricted in Google Cloud Console (package name and signing certificates).

## Threats, mitigations and residual risk
- Cloud backup or USB backup copying app files off the phone: blocked.
- Tijori content visible over the lock screen: limited to reminder launches.
- Residual: tapping a Tijori reminder from the lock screen opens Tijori over
  it; Tijori's own app lock (ADR-009) still applies.

## Privacy and metadata exposure impact
Less data leaves the device (no Android backup). No new data collected.

## Compatibility, migration and recovery
Testers on Android 7–9 no longer receive updates. Uninstalling or changing
phones still recovers data through device linking or a backup code. With the
minimum at Android 10, the `READ_EXTERNAL_STORAGE` permission requested by a
library for Android 9 and older no longer appears in the app.

## Performance, scalability and cost impact
None.

## Tests, monitoring and rollback
Debug and release builds with a merged-manifest check (minSdk 29,
allowBackup false, no showWhenLocked on the activity). Manual on a real
phone: a reminder rings over the lock screen; Tijori does not appear over the
lock screen otherwise. Rollback: revert the manifest, MainActivity and
minSdk changes.

## Independent approvals and date
Product owner approval 2026-11-20. Real-device test pending.

## Addendum (2026-11-21): minimum lowered to Android 9 (API 28) for now
A tester's phone runs Android 9, which could not install the Android 10
build. The minimum is lowered to Android 9 (API 28) temporarily, at the
product owner's request, and is planned to return to Android 10 (API 29)
later. Android 9 has received no security patches since early 2022; this is
accepted as a temporary risk during testing. Android backup stays off, and
lock-screen display stays limited to reminders. Both work on Android 9.
