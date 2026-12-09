# ADR-021: Fixed codes for categories and sub-types (partner data)
Status: Accepted | Date: 2026-12-09 | Owners: Pournima | Reviewers: Pournima (product owner)

Related: ADR-014 (per-type forms), ADR-017 (partner app and portal).

## Context
- Partners send data to a family (ADR-017), and each delivery names a
  category.
- Until now a delivery used the app's internal names (`bank`, `property`),
  and the sub-type was free text the server didn't check. A partner could
  send "FD", "Fixed Deposit" or a typo, and the family would see it as
  written.
- Partners need a stable, documented list their own systems can use for
  years.

## Decision
1. **Every category has a 4-digit code; every sub-type has a code
   `CCCC-SSSSS`.** Values come from the product team's sheet
   *categories_subcat_with_ids* (9 Dec 2026). Example: `0001` Bank account,
   `0001-00005` Fixed deposit.
2. **The list lives in the server code** (`backend/app/services/category_codes.py`)
   and is the single source of truth. The sheet is a planning copy only.
   Each code points at an app category id and a type-spec id (ADR-014), so
   the names families see come from the app, with its correct spellings.
3. **Codes never change.**
   - A new sub-type takes the next number at the end of its category; a new
     category takes the next number (`0033`).
   - A removed sub-type or category is marked retired; its number is never
     reused.
   - Renaming keeps the code. The order shown in the app is separate from
     the codes.
   - An automated test (`tests/test_category_codes.py`) fails if an issued
     code is changed, removed or reused.
4. **Partners send codes only.** Each delivery carries `category_code` and
   `subtype_code`. The server refuses it, with a clear error, if either code
   is unknown or retired, the sub-type doesn't belong to the category, or
   the category isn't allowed for that partner.
5. **Inside Tijori, codes map to the app's own categories and sub-type
   names.** The family sees the record in the right category with the
   correct sub-type name.
6. **Partners can see their list:** `GET /api/v1/partner/categories` returns
   the codes and names they may use.
7. **Not open to partners for now:**
   - Bank deposits and Medical history get no codes.
   - Medical records (`0027`) is reserved; partners can't use it until its
     sub-types are decided.
8. **No transition period.** Partner deliveries are switched off in
   production, so no partner uses the old text names; the API accepts codes
   only.

## What doesn't change
- Encryption: record content is still sealed on the partner's side.
- The family's own app: users never see codes.
- Partners' allowed categories stay stored as the app's internal names;
  codes are converted at the partner API. No database change.

## Security and privacy
- Category and sub-type were already visible to the server as labels; only
  content is encrypted. Unchanged.
- Stricter checking: a partner can no longer put arbitrary text in the
  sub-type label.
- Risk: low. No encryption change, no new package, no database change.

## Rollback
Revert the change. Deliveries made in the meantime are stored with the
app's own names, so they stay readable.

## Open items
- Medical records sub-types (including Test report and Discharge summary):
  a later decision.
- Partner-facing documentation of the full code list beyond
  `backend/PARTNER_API.md`.
