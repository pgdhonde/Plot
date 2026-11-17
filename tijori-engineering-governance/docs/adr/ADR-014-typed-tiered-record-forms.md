# ADR-014: Typed, tiered record forms (category schema v2)
Status: Accepted (implementation after the 25–26 Nov 2026 event) | Date: 2026-11-17 | Owners: Pournima | Reviewers: Pournima (product owner)

Source: the product owner's "Category & type field design" sheet (50 types,
17 main categories).

## Context and security/data boundaries
Each category has one field list for all its types (`fields` +
`more_fields`), so an FD and a recurring deposit, or a flat and farm land,
get the same questions, and there are no type-specific document
suggestions. The sheet defines, per type, essential / helpful / additional
fields, a document prompt for each tier, and simplification rules
(subtypes and purposes instead of separate forms, links between records,
privacy guardrails).

Constraints:
- Each stored value's field name is part of its encryption
  (`SealContext.field(recordId, fieldKey)`). Renaming a field would mean
  re-encrypting that value on the owner's phone.
- Shares list the field names they cover (`field_scope`); recipients' keys
  are stored per field.
- The server does not check field names against the category.
- Categories reach the app from `GET /categories`. Builds 11 and 12 read
  `types`, `fields` and `more_fields`.

## Options evaluated (including no change)
1. No change. Rejected: forms stay generic.
2. A separate category per type. Rejected: explodes the category list and
   contradicts the sheet's "few forms, many variants".
3. Per-type specs inside each category (schema v2), with stable field keys.
   Chosen.

## Decision and rationale
1. **Schema v2.** Each category gains `type_specs`. Each type has an `id`, a
   user-facing label, aliases (old type names that map to it), fields in
   three tiers (essential: shown when adding; helpful: one tap away;
   additional: under "More details"), and a document prompt per tier. Each
   field has a stable key, a label, a kind (text, date, amount, number,
   select, masked, person, linked record) and optional options. The number
   of essential fields follows the sheet for each type; there is no fixed
   maximum. Category-level settings say whether the subtype / purpose
   selector shows and which types sit under "Other".
2. **Stable keys, separate from labels.** Existing fields keep their current
   names as keys, so no stored value is re-encrypted and no share breaks.
   New fields get new keys. Labels can change freely.
3. **Old builds keep working.** `GET /categories` still returns today's
   `types`, `fields` and `more_fields` unchanged, with `type_specs` and
   `schema_version: 2` alongside. Field names are shared, so a value saved
   by either form shows in both.
4. **Existing records.** The stored type is matched through aliases;
   unmatched records open in the category's "Other" form. Any stored value
   not in the new form shows under "Other details" and stays editable.
   Nothing is dropped or re-encrypted.
5. **Linked records.** Fields such as Linked vehicle, Property linked or
   Pledged asset use the existing record links (a picker), so vehicle →
   insurance → loan chains appear on the record page and the map.
6. **Privacy guardrails (in the app).** Masked fields (account and card
   numbers) show only the last 4 digits and stay behind the existing
   password check. Labels or values that look like CVV, PIN, OTP,
   passwords, seed phrases, recovery codes or private keys are refused.
   Medical and Legal types keep normal per-record sharing.
7. **Savings & deposits is removed.** It becomes "Bank deposits" (Fixed
   Deposit, Recurring Deposit), keeping its internal id `savings` so
   existing records stay put. Small savings moves to Investments →
   Government Savings / Provident Fund (PPF, EPF, VPF, NPS, APY, NSC, KVP,
   SSY, SCSS via a scheme selector). Cash becomes "Cash at home" in
   Jewellery & precious metals, renamed "Valuables & cash". Existing Small
   savings and Cash records are not moved; they open in the "Other" form
   with every value visible. While `typedFormsEnabled` is off, the
   category stays hidden in the app (`savingsCategoryEnabled = false`)
   with its code and records kept.
8. **One page replaces the step-by-step form.** Add: type picker, whose
   record it is, essential fields, the essential document prompt with an
   Attach button, then "Add more details" (helpful fields and their
   prompt), then "More details" (additional), then Save. The guided steps
   and the "Guided / All fields" switch go. Edit uses the same page; a
   tier opens automatically if any of its fields has a value. Voice notes
   and files stay on the page.
9. **Categories the sheet doesn't cover** (tax, education, utilities,
   traditions, recipes, emergency info, health history, crypto, the
   documents vault, people to be careful with) keep their fields, split
   into the three tiers for product-owner review.
10. **Rollout** behind `typedFormsEnabled`: the additive server change goes
    first, then the app. Off returns to today's forms, including the
    step-by-step form.

## Threats and mitigations
- Lost or garbled values: keys don't change; unknown stored fields stay
  visible; tests open old records in new forms.
- Broken shares: existing keys are unchanged, so `field_scope` stays valid.
  New fields aren't shared until the owner shares them.
- Secrets entered by mistake: the guardrail validator, and hints next to
  masked fields.
- Partner deliveries by field name keep working because old names remain
  keys; `PARTNER_API.md` gets a note on new names.

## Privacy and metadata
No change in what the server sees: type labels are already visible
metadata and all values stay encrypted on the phone. The privacy policy
needs no change.

## Compatibility, migration and rollback
No new tables or columns; categories are reference data in code. Rollback:
turn off `typedFormsEnabled` and/or redeploy the previous category file.
Records are untouched either way.

## Tests
- Server: every type has valid unique keys; the old `fields` /
  `more_fields` cover every key; aliases map all of today's type names.
- App: each type shows the right essential fields; tier reveal; the right
  document prompt; changing type keeps typed values; an old record shows
  all stored values; masked display; forbidden secrets refused;
  linked-record fields create links; shares still decrypt; the new page
  for Add and Edit; the old guided-form tests run only while the switch is
  off.
- Two-phone check: an existing shared record still opens for the recipient.

## Plan
0 decisions (done) · 1 this ADR · 2 sheet → data script plus a mapping table
(old → new fields and types) for review · 3 server · 4 app form engine and
the one-page form · 5 record page · 6 compatibility · 7 screenshots and a
preview build · 8 release. About 4½–6½ working days, on `develop`, after
the event.
