# ADR-023: Chunked file encryption (Tijori stream v1)
Status: Proposed | Date: 2026-12-19 | Owners: Pournima | Reviewers: Pournima (product owner); independent crypto reviewer (to be named)

Amends ADR-013 (attached files), ADR-017 (partner shares and deliveries)
and ADR-020 (file types) for file contents and size limits only. Envelope
v2 key wrapping is unchanged. Depends on ADR-019 (AWS Mumbai) for storage.

## Context and security/data boundaries
Today each file is encrypted on the device as one AES-256-GCM blob under
its own random key (DEK), sent in one request as base64 JSON and stored in
Postgres (`attachments.ciphertext`). Limit: 10 MB per file.
Problems: no larger files; the whole file must sit in memory on the phone
and in the browser (several copies during encryption and base64); a
dropped connection restarts the upload; large files make the database,
its backups and restores heavy.
Boundary unchanged: the server only ever stores ciphertext, never keys or
readable content. Keys are made and used only on devices (and on partner
systems for partner shares and deliveries, ADR-017).

## Options evaluated (including no change)
1. No change. Rejected: plans offer up to 2 GB of storage per account, and
   10 MB per file does not fit large scans, photos or short videos.
2. Raise the limit and keep one blob. Rejected: memory use on phones and
   browsers, no resume, and AES-GCM in one call needs the whole file.
3. Our own chunk format. Rejected: breaks "no custom crypto without
   review"; truncation and reordering are easy to get wrong.
4. libsodium secretstream (XChaCha20-Poly1305). Rejected: adds a native
   dependency to the app and to partner systems.
5. STREAM construction over AES-256-GCM with an HKDF file key (the design
   behind Google Tink's AES-GCM-HKDF streaming AEAD). Chosen: published
   and analysed, uses only primitives already in use (`cryptography` in
   Dart and in Python), and is straightforward for partners.

## Decision and rationale
1. **Format "Tijori stream v1".**
   - Header (45 bytes): `"TJS1"` ‖ `0x01` ‖ `log2(chunk size)` ‖
     `salt[32]` ‖ `prefix[7]`. Salt and prefix come from a secure random
     generator, fresh for every file.
   - File key: `K = HKDF-SHA256(ikm = DEK, salt = salt,
     info = "tijori-stream-v1|" + context, length = 32)`. The context is
     the one used for the file today (for example
     `shr:<share id>|file:<file id>|content`).
   - Chunk i: `nonce = prefix ‖ uint32_be(i) ‖ last-flag` (`0x01` for the
     final chunk, else `0x00`); `ct_i = AES-256-GCM(K, nonce, chunk_i,
     aad = header)`.
   - Chunk size 1 MiB of plaintext; every chunk except the last is exactly
     that size; an empty file is one empty final chunk; chunk count =
     max(1, ceil(size / 1 MiB)).
   - Stored as header ‖ ct_0 ‖ … ‖ ct_(n-1); chunk i starts at byte
     `45 + i × (1 MiB + 16)`.
2. **Keys and sharing unchanged.** One fresh DEK per file, wrapped with
   envelope v2 exactly as today (family, shared people, firm and staff
   keys). Sharing inside the family re-wraps only the DEK; chunks are not
   re-encrypted. Partner shares and deliveries use their own contexts, so
   the sender makes a new sealed copy, as today.
3. **Decryption rule.** A file is complete only when every chunk verifies
   and the final chunk verifies with the last-flag. A partly verified
   file is never shown, saved, shared or exported. The chunk count sent
   by the server is untrusted; a shortened count fails at the false
   "last" chunk.
4. **Old files stay readable.** `attachments.format` = `whole-v1`
   (default) or `stream-v1`. Nothing is re-encrypted. Read support for
   `whole-v1` is never removed.
5. **Upload sessions and raw bytes.** New endpoints start an upload
   (plan storage checked against the full size, chunk count fixed),
   accept each chunk as raw bytes (exact length checked; sending the same
   chunk again is safe), finish (all chunks present) and cancel. Downloads
   by chunk or HTTP Range, with the usual default-deny access checks.
6. **Largest file: 200 MB per file** on every plan and for partner
   deliveries (server setting `TIJORI_MAX_FILE_MB`, default 200). Each
   plan's total storage still applies, so a file only fits if there is
   room (Base has 100 MB in total, so it cannot hold one 200 MB file).
   Partners still sending `whole-v1` stay at 10 MB.
7. **Partner delivery safeguards.** Unaccepted deliveries per customer are
   capped (`TIJORI_DELIVERY_INBOX_MB`, default 300). An accepted delivery
   counts against the customer's plan storage, and the customer is told if
   there is no room. Each partner firm can upload at most
   `TIJORI_PARTNER_DAILY_MB` (default 500) per day across all its
   customers. All limits are server settings and can be raised per firm
   later without a new app. They do not apply to files a customer shares
   with a firm.
8. **Resumable uploads from the start.** The app keeps the session id and
   which chunks have arrived, and continues after a dropped connection or
   restart. The DEK is kept only in wrapped form, never stored in plain
   form. Unfinished sessions expire after 24 hours and a daily job deletes
   them.
9. **Storage: S3 in Mumbai (ap-south-1)** behind a storage interface,
   same region and account as the database (ADR-019). Private bucket,
   blocked public access, server-side encryption on top of our own
   encryption, access only from the server's role. Objects are keyed by
   random ids, never by names or user details. The feature goes live in
   production only after production has moved to AWS; until then
   production keeps `whole-v1` at 10 MB.
10. **On-device text extraction and OCR** only for files up to 20 MB
    (they need the whole file in memory).
11. **Rollout in two releases.** Release N reads `stream-v1` everywhere
    (apps, web, server) but never writes it. After a minimum app version
    is enforced, release N+1 writes it behind `TIJORI_STREAM_FILES`
    (off|on, default off) and an app define; staging first.
12. **Partner firms opt in.** `PUT /partner/capabilities` declares
    `stream-v1`. Until a firm declares it, apps send that firm `whole-v1`
    only, and files over 10 MB cannot be shared with it (the customer is
    told why). Partner deliveries may keep using `whole-v1` up to 10 MB.

## Threats, mitigations and residual risk
| Threat | Mitigation |
|---|---|
| Chunks reordered, repeated or swapped | Chunk number in the nonce |
| File cut short (truncation) | Last-flag in the nonce; completeness rule (decision 3) |
| Extra data after the last chunk | Rejected: nothing may follow the final chunk |
| Chunks moved between files or contexts | Per-file key from a fresh DEK, salt and the context |
| Header changed (chunk size, salt, prefix) | Header is the AAD of every chunk and feeds the key |
| Nonce reuse | Fresh key per file; counter nonces; DEK, salt and prefix never reused |
| Server or storage breach | Only ciphertext and wrapped keys stored, as today; private S3 bucket |
| Partial plaintext shown from a tampered file | Completeness rule; temporary files in app-private storage, deleted after use |
| Abuse: huge or endless uploads | Plan storage checked at start, exact chunk lengths, fixed chunk count, 24-hour expiry, rate limits |
| A partner fills a customer's storage or our servers | Inbox cap, per-firm daily limit, accepted deliveries count against the plan |
| Someone else's upload session | Session bound to user (or partner) and record; default-deny checks on every call |
| Old app cannot read a new file | Two-release rollout and minimum app version (decision 11) |
| Partner system implements reading wrongly | Opt-in capability, shared test values, staging tests first |

Residual risk:
- The chunk count reveals the file size to about 1 MiB. The exact size is
  already visible today (`size_bytes`).
- A modified client could upload garbage chunks. Other devices reject the
  file when it fails to verify, and it still counts against the
  uploader's own storage.
- Decrypted data sits in device memory or temporary files while in use,
  as today.

## Privacy and metadata exposure impact
No new personal data. New metadata visible to the server: format, chunk
size, chunk count and the 45-byte header (random values only). Upload
timing per chunk is visible, as request timing is today. Files stay in
India (Mumbai) once ADR-019 is complete. The privacy policy will be
checked; any wording change is drafted in chat first.

## Compatibility, migration and recovery
- Additive, reversible migrations: new columns on `attachments`
  (`format` default `whole-v1`, `chunk_size`, `chunk_count`,
  `stream_header`, storage key), the same on delivery and share files,
  new table `upload_sessions`, partner capability column, and the
  per-firm upload counters.
- No existing data changes. Rollback: switch off `TIJORI_STREAM_FILES`;
  apps write `whole-v1` again; stored stream files stay readable.
- Account, record, plan, share and delivery deletion also delete the S3
  objects; a daily check removes objects with no database row.
- S3 versioning and backups follow the database's retention, so a
  restored database matches its files.
- Download my data decrypts piece by piece into the ZIP.

## Performance, scalability and cost impact
- Peak memory falls from several times the file size to about 2 MiB per
  file being encrypted or decrypted.
- Raw-byte upload saves about 33% bandwidth compared with base64.
- The database holds only metadata, so it stays small and quick to back up.
- S3 Mumbai storage is far cheaper per GB than database storage; data
  transfer out to users is the main new cost and is watched monthly.
- Encryption cost is the same as today (AES-GCM), plus one HKDF per file.

## Tests, monitoring and rollback
- Shared test values checked in CI by Dart (app) and Python
  (`tools/partner_send.py`), as for envelope v2.
- Negative tests: reordered, missing, extra and foreign chunks; changed
  header; wrong chunk length; empty, exactly 1 MiB and exactly 2 MiB
  files; false chunk count.
- Server tests: plan storage at start; exact chunk lengths; finish with
  missing chunks; other users' and other partners' sessions refused;
  resume after a break; expiry cleanup; deletion removes every object;
  inbox cap and per-firm daily limit.
- Monitoring: counts of started, finished and expired uploads; failed
  finishes; storage use per plan; S3 size and transfer cost.
- Rollback as in Compatibility.

## Independent approvals and date
HIGH RISK (new crypto format, file sharing, partner interface, production
storage). Before merge: threat model reviewed and an independent crypto
review of the format, the Dart and Python code and the test values.
Product owner: Pournima, design and limits approved 2026-12-19.
Independent reviewer: (pending).
