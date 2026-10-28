# ADR-002: Hindi/Marathi document reading and on-device PDF reading

- Status: Proposed — implemented behind review
- Date: 2026-10-21
- Owners: Tijori engineering
- Related: `ZERO_KNOWLEDGE_CRYPTO_SPEC.md`, audit 2026-10-09 (M9: plaintext
  temp files), ADR-001

## Context

"Scan a document" reads a photo on the device, sorts it into a category and
fills the form. Two gaps:

1. **Script.** Only the Latin OCR model was used. Marathi and Hindi
   documents (Mahavitaran bills, 7/12 extracts, sale deeds, bilingual Aadhaar,
   LIC letters) came back as empty or garbled text, and Devanagari digits
   (०–९) were never read as numbers.
2. **PDF.** Picking a PDF showed "Reading PDFs isn't supported yet", although
   most e-bills, e-policies and statements arrive as PDFs.

Constraint from the product owner: documents must never be sent to a server;
extraction must happen on the user's device.

## Decision

### Devanagari OCR

| Platform | Engine | Added |
|---|---|---|
| Android | ML Kit `text-recognition-devanagari:16.0.1` (bundled model) | ~0.8 MB model assets |
| iOS | `GoogleMLKit/TextRecognitionDevanagari ~> 9.0.0` | similar |
| Windows | `Windows.Media.Ocr` hi-IN and mr-IN engines, **if the user has installed those language packs** | nothing bundled |

- Each image is read by the Latin model and the Devanagari model. Only
  lines containing Devanagari are taken from the second (its Latin is less
  accurate); duplicate lines are dropped (`mergeScripts`, `dedupeLines`).
- If the Devanagari model fails to load, reading falls back to Latin only.
- Devanagari digits are mapped to 0–9 (`normalizeDigits`) before sorting and
  parsing, so amounts, dates and numbers parse as they do on English documents.
- Hindi and Marathi labels were added to the sorter clues (`document_kinds.dart`),
  the bill reader (ग्राहक क्रमांक, देय रक्कम, देय दिनांक, पत्ता…) and the property
  reader (क्षेत्रफळ, हे.आर, गुंठे, चौ.फू., बाजारमूल्य, सदनिका, शेतजमीन…).
  Devanagari patterns avoid `\b`, which does not treat Devanagari as word
  characters in Dart.

### PDF reading — `pdfrx 2.4.8` (pinned)

- MIT licence; uses the PDFium engine (BSD-3 / Apache-2.0), bundled as a
  native library (~6.4 MB uncompressed on arm64, ~4.2 MB on armv7).
- Runs entirely on the device. No network calls.
- Reads at most the first 4 pages (key details are at the top).
- **Digital PDF:** the page's own text is used (`loadStructuredText`).
- **Scanned PDF** (fewer than 40 letters/digits of text): each page is drawn
  at ~2400 px on its longest side and read with the OCR above.
- Password-protected or damaged PDFs show "Couldn't read this PDF"; the user
  picks the category by hand and the file is still attached (encrypted).

### Temporary files (audit M9)

The OCR engines need a file path. A rendered PDF page is written as PNG to
the **app's own cache directory** (`getTemporaryDirectory()`, not readable by
other apps), read, and deleted in a `finally` block straight after. The
original PDF bytes stay in memory and are never written by the reader. This is
the same treatment as the existing camera/gallery cache copies.

## Consequences

- Release APK grows by roughly 3–4 MB per ABI (PDFium + Devanagari model,
  compressed). The debug APK (all ABIs, unstripped) grew 219 → 262 MB.
- Scanning takes about twice as long on Android/iOS (two OCR passes). Acceptable
  for a one-off import; revisit if users scan in bulk.
- Windows users only get Devanagari if the Hindi/Marathi OCR packs are
  installed (Settings › Time & language › Language & region).
- PDFs with legacy (non-Unicode) Devanagari fonts such as Kruti Dev have a
  text layer that is not real Hindi text. Those will sort poorly; a later
  change could fall back to OCR when Devanagari-looking PDFs produce no
  Devanagari characters.

## Verification

- `test/devanagari_test.dart`: digit normalisation, script merge and
  dedupe, a Marathi MSEDCL bill with Devanagari digits, a Hindi JVVNL bill,
  a bilingual Aadhaar (number still masked), a Marathi 7/12 extract with
  area in हे.आर, and the scanned-vs-digital PDF threshold.
- `flutter analyze`: clean. `flutter test`: all pass. Debug APK builds.
- Not yet verified on a real device with a real Marathi bill photo and a
  scanned PDF. That should be done before release.

## Rollback

Remove `pdfrx` from `pubspec.yaml`, the Devanagari dependency from
`android/app/build.gradle.kts` and `ios/Podfile`, and restore the
"PDFs not supported" branch in `smart_import_screen.dart`. No stored data or
schema depends on this change.
