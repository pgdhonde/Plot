# ADR-013: Sharing attached files with a record
Status: Accepted | Date: 2026-11-07 | Owners: Pournima | Reviewers: Pournima (product owner)

HIGH RISK: changes who can read encrypted files (key re-wrapping, server
access rules, one new table).

## Context and security/data boundaries
Sharing a record shares the details (fields) the owner picks: on the owner's
device each field's DEK is unwrapped and wrapped again to the recipient's
pinned public key, and the server stores that copy (R15, R16; ADR-005/007).

Attached files (photos, PDFs, voice notes) were never shared. The server
returned them only to the record's owner ("share grants cover fields, not
files"), and each file's name and content DEKs were wrapped only to the
uploader. A recipient's Documents tab showed "Could not load attachments".
Families expect a shared record to come with its documents.

Only a record's owner can upload files to it (`can_write_record`), so the
owner can always unwrap every file on their record.

## Options evaluated (including no change)
1. No change, with a clear "files aren't shared" message. Rejected by the
   product owner: members must see the files.
2. Re-wrap file keys for recipients, the same way fields are shared. Chosen.
3. Re-encrypt each file for each recipient. More upload traffic, no gain.

## Decision and rationale
Files are shared like fields, with no new cryptography
(`rewrapDekForRecipient`, the recipient's key pinned and checked first).

- Share sheet: a Files section lists the record's files. All are ticked by
  default (decision 1a); the owner can untick any.
- The owner's device re-wraps each ticked file's name DEK and content DEK to
  the recipient. The server stores them in `attachment_wraps` (file,
  recipient key, wrapped name DEK, wrapped content DEK) and records the
  files in the grant's new `attachment_scope`.
- Files added later are shared automatically with everyone the record is
  already shared with (decision 2b): after an upload, the owner's device
  re-wraps the new file for each active share (`POST
  /attachments/{id}/share-wraps`). If that fails, the file is still saved
  and the owner is told it wasn't shared; opening the share again fixes it.
- Recipients view files only inside Tijori (decision 3b): images and PDFs
  in a built-in viewer, voice notes in the built-in player. No "open in
  another app", save or share, and screenshots are blocked on that screen
  (`SecureContent`, ADR-009). Owners keep opening their own files as before.
  *Amended 2026-12-09 by ADR-020: shared Word, Excel and PowerPoint files
  can be opened in another app after a warning; everything else stays
  view-only inside Tijori.*
- A recipient sees only the shared files, read-only (no upload or delete),
  and their device checks the file came from the record's owner.
- Access ends, and the recipient's wrapped copies are deleted, when a file
  is unticked, the share is stopped, the person is removed from the family,
  the file is deleted, or either account is deleted. An expired share stops
  access at once (the server checks expiry on every read).

## Threats, mitigations and residual risk
- Wrong recipient or swapped key: keys are pinned; a changed key pauses
  sharing (ADR-007), the same as fields.
- Server tries to read files: it holds only wrapped DEKs it cannot open.
- Recipient reads a file outside the scope: the server returns only files
  in the grant's scope that have a wrap for the recipient's trusted key;
  everything else is 404.
- Residual: a recipient who has seen a file can photograph the screen.
  Stopping a share ends access through Tijori but cannot recall what they
  saw. The share sheet says so.

## Privacy and metadata exposure impact
The server learns which files are shared with whom (ids only). File names,
contents and keys stay encrypted. The privacy policy and Privacy & Data
Controls must say that sharing a record shares its details and, if ticked,
its files.

## Compatibility, migration and recovery
- New table `attachment_wraps` (create_all) and new column
  `share_grants.attachment_scope` (JSON, default `[]`) via
  `core/migrations.py`. Existing shares keep covering details only until
  the owner opens and saves them again.
- Recipients on app builds before this change can't open shared files
  until they update.
- Rollback: drop the table and column (`downgrade`); shares fall back to
  details only.

## Performance, scalability and cost impact
One extra small row per shared file per recipient. Sharing a record with
many files does two re-wraps per file on the owner's device (milliseconds).

## Tests, monitoring and rollback
Backend: share with files; recipient lists and downloads only shared files;
unshared file 404; unticking, revoke, expiry, removing the person, deleting
the file and deleting either account remove access; recipient cannot
upload or delete; auto-share after upload; wraps for another record's grant
refused. App: files ticked by default; recipient sees read-only files in the
in-app viewer with no open-outside option; owner flow unchanged. Audit
events: `attachment.share`, existing `share.create` / `share.revoke`.

## Independent approvals and date
Product owner approved decisions 1a, 2b, 3b on 2026-11-07.
