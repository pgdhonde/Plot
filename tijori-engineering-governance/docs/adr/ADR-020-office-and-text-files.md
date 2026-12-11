# ADR-020: Word, Excel, PowerPoint, CSV and text files
Status: Accepted | Date: 2026-12-09 | Owners: Pournima | Reviewers: Pournima (product owner)

Amends ADR-013 decision 3b for Office files only.

## Context and security/data boundaries
Attachments today: images, PDF and voice notes, up to 10 MB each, encrypted
on the device. Users want to keep Office documents and simple data files.
The server only ever sees ciphertext, so it can't check what a file
contains: any check has to happen on the device before encryption.

## Options evaluated (including no change)
1. No change. Rejected by the product owner.
2. Accept every Office format. Rejected: the old binary formats and
   macro-enabled files are the usual way Office files carry malware, and
   the old formats can't be checked reliably on the device.
3. Accept the modern formats plus CSV and TXT, checked on the device. Chosen.

## Decision and rationale
1. **Accepted for files people add themselves:** `.docx`, `.xlsx`, `.pptx`,
   `.csv`, `.txt`. The 10 MB limit is unchanged.
2. **Refused:** the old Office formats `.doc`, `.xls`, `.ppt`; macro-enabled
   files `.docm`, `.xlsm`, `.pptm`; password-protected Office files. The app
   explains why and how to save the file in an accepted form.
3. **On-device check before upload.** Office: the file must be a real Office
   package of the type its name says (the right main part inside), with no
   macros (`vbaProject.bin`) and no ActiveX controls. CSV and TXT: the file
   must be text, with no binary content.
4. **Opening.** Owners open Office files in another app on the phone (as
   PDFs today); on the web they download. CSV and TXT are shown inside
   Tijori, for owners and for people a record is shared with, view-only
   like photos and PDFs.
5. **Amends ADR-013 decision 3b, for Office files only.** People a record is
   shared with can open a shared Office file in another app, after a
   warning. Tijori can't display these files itself, so view-only can't be
   kept for them. Photos, PDFs, voice notes, CSV and TXT stay view-only
   inside Tijori.
6. **The owner is told when sharing:** the share sheet notes that shared
   Word, Excel and PowerPoint files can be saved or forwarded by the person.
7. **Partner deliveries are unchanged:** images and PDF only (ADR-017).

## Threats, mitigations and residual risk
- Malicious Office files: macro and ActiveX parts are refused on the device.
  Mobile Office apps don't run macros, but a file downloaded on the web
  could later be opened in desktop Office, which is why the device check
  matters.
- Content leaving Tijori: an Office file opened in another app can be saved
  or forwarded there. Owners accept this for their own files, as with PDFs
  today. For shared files the recipient is warned, and the owner is told at
  sharing time. Stopping a share can't recall a copy the recipient already
  saved elsewhere.
- A renamed file pretending to be another type: caught by the device check.
- Residual: an app that skips the device check (modified client) could
  upload any bytes under an accepted type; the server can't see contents.
  Other members' apps still treat the file as untrusted and open it only in
  the phone's own apps.

## Privacy and metadata exposure impact
No new data is collected. The server records the file type, as today. The
privacy policy wording on files is checked; a change, if needed, is drafted
in chat first.

## Compatibility, migration and recovery
- No schema change. Server: five more types in the allowed list; partner
  deliveries keep their own list.
- Recipients on older app versions can't open shared Office, CSV or TXT
  files until they update ("Could not open the file").
- Rollback: remove the types from the server's allowed list. Files already
  uploaded stay readable by their owners.

## Performance, scalability and cost impact
The device check reads only the Office package's file list (and the text
file once); no extra upload or server work.

## Tests, monitoring and rollback
Backend: the new types are accepted for attachments and refused for partner
deliveries. App: the checks accept real files and refuse old formats,
macros, ActiveX, wrong content and binary "text"; recipients see the
warning before an Office file opens; CSV and TXT open in the in-app viewer;
the share sheet shows the note when Office files are ticked.

## Independent approvals and date
Product owner approved the decision and the user-facing text on 2026-12-09.

## Amendment 1 (2026-12-10): owners can download their own PDFs on the web
**Context.** On the website, PDFs don't open: showing them would need a PDF
reader loaded from outside Tijori, which the website never does (ADR-008).
Owners, including those who accepted a firm's document (ADR-017), had no way
to read their own PDFs on a computer.

**Options.** (1) No change: rejected by the product owner. (2) Download, as
for Office files: chosen. (3) The browser's own PDF viewer: needs a change to
the website's security rules. (4) A PDF reader hosted by Tijori: a bigger
change, possible later.

**Decision.**
1. On the web, the owner of a record can download its PDFs, after a warning,
   the same way as Office files (decision 4).
2. PDFs in records shared with you stay view-only and open only in the phone
   app (ADR-013 decision 3b unchanged for PDFs).
3. Nothing changes on the phone, and nothing changes on the server.

**Threats and residual risk.**
- **The downloaded copy is unencrypted on the computer.** Tijori can't
  protect it, delete it, or stop it from being copied or synced (for
  example, to a cloud drive). The owner is warned before every download.
- **A PDF can carry harmful content** (scripts or links) that a desktop PDF
  reader may act on. This matters most for PDFs from firms. Tijori can't
  scan the contents, because the server only sees encrypted data. Residual
  risk: accepted, the same as for Office files.
- **A shared or public computer** may keep the file in Downloads. The
  warning says so.

**Rollback.** Remove PDFs from the web download rule. No data changes.

**Tests.** On the web, an owner's PDF shows the warning and downloads only
after "Download". A PDF in a record shared with you still shows the "open the
Tijori app on your phone" message. Nothing changes on the phone.

**Approval.** Product owner approved the amendment and the warning text on
2026-12-10.
