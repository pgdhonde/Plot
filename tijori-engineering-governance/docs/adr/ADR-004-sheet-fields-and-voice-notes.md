# ADR-004: Category attributes from the product sheet, and encrypted voice notes

- Status: Proposed — implemented behind review
- Date: 2026-10-22
- Owners: Tijori engineering
- Related: ADR-002 (temporary files), `ZERO_KNOWLEDGE_CRYPTO_SPEC.md`

## Context

The product team's form sheet ("Sheet 1") lists attributes per category, plus
an "Audio" / "Recording" row on most forms. The audio row means a voice note
the user records, and it must be encrypted like everything else.

## Decision

### Attributes: `more_fields`

- Each category gains `more_fields` (backend `MORE_FIELDS`, served with the
  categories). The add and edit forms show them after the core `fields`,
  in the same groups. 86 attributes across 15 categories.
- They do **not** count towards readiness: scoring still uses the core
  `fields`, so existing records keep their scores.
- Existing field names are kept. Values are stored under the field name, so
  renaming "Lender" to "Loan Agency/Bank Name/NBFC Name" would orphan saved
  values. Sheet rows that match a core field are mapped, not duplicated.
- Sheet rows covered elsewhere: "On name of" / owner → the "Whose is it?"
  choice (which now shows the user's own name, "Me (Pournima)"); "Type of …" →
  category types; title or name of the item → the record name; documents,
  files, pictures → encrypted attachments, which the add form can now add for
  every category.
- Values are encrypted on the device like every other field.

### Voice notes

- Recorded with `record 7.1.1` (BSD-3) as AAC-LC in `.m4a`: mono, 64 kbit/s,
  at most 10 minutes (about 5 MB, under the 10 MB attachment limit). Played
  with `audioplayers 6.8.1` (MIT).
- A voice note is an attachment with `kind = "audio"` and
  `mime_type = "audio/mp4"`. Its name and content are sealed with their own
  DEKs on the device; the server stores only ciphertext. The backend allows
  the new kind and type, and still refuses other audio types.
- **Temporary files:** while recording, audio goes to a file in the app's
  own cache. When recording stops, the file is read into memory and deleted
  (cancelling also deletes it). For playback, the decrypted audio is written
  to a private temporary file that is deleted when the player closes. This
  is the same treatment as rendered PDF pages (ADR-002) and opened PDFs.
- Permissions: Android `RECORD_AUDIO`; iOS `NSMicrophoneUsageDescription`.
  Windows uses its system microphone setting.
- As with all attachments, voice notes are visible to the record's owner and
  family writers, not to people a record is shared with (shares cover fields,
  not files).

## Not done (needs a product decision)

- Sheet sections with no Tijori category: **Transaction**, **Pending
  Payment**, **Birthday**, **Anniversary**.
- **Traditions** has no attributes in the sheet. **Crypto**, **Business**,
  **Service Provider** and **Jewellery** list only an owner row, which the
  "Whose is it?" choice covers.
- Photo/Video "upload date" and "uploader" are recorded automatically with
  each attachment and are not form fields.

## Verification

- Backend: `test_voice_note_is_stored_encrypted`; full suite passes.
- App: `test/category_fields_test.dart` (more fields after core, readiness
  unchanged, grouping and masking, voice note type, form shows more fields,
  voice notes and "Me (name)"); full suite passes. Android and Windows debug
  builds succeed.
- Not yet verified on a device: recording and playback with a real
  microphone.

## Rollback

Remove `MORE_FIELDS`. The app treats a missing `more_fields` as empty. Remove
the two dependencies and the "audio" kind; voice notes already saved stay
encrypted and can still be deleted.
