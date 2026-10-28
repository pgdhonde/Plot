# ADR-003: Guest families — seeing what another family shared with you

- Status: Proposed — implemented behind review
- Date: 2026-10-21
- Owners: Tijori engineering
- Related: ADR-001, `AUTHENTICATION_AUTHORIZATION_SPEC.md` (model A: sharing
  grants access)

## Context

A family adds people to its **people list** (`family_contacts`) to share
records with them. Adding someone never made them a **member**
(`family_members`), so the other family did not appear in their family
switcher. What was shared reached them only through the separate
"Shared with you" inbox. Product requirement: when a user is added to another
family, that family must appear in the switcher, and opening it must show
what that family shared with the user.

## Decision

- `GET /families` returns the user's memberships first, then every family
  whose people list contains the user's email, with `role = "guest"`. A user
  who is also a member is listed once, with the member role.
- `GET /families/{id}/records` accepts members **or guests**
  (`require_family_view`). The result is unchanged in kind: the caller's own
  records plus records with an active, unexpired share grant to them, and
  only the granted fields. A guest owns nothing there, so they get exactly
  the records shared with them.
- Everything else under a family stays **members only**: people list,
  tasks, plans, links, instructions, check-ins, creating records. A guest
  gets 404 for these, as before.
- Removing the person from the people list removes the family from their
  switcher and their access, along with the existing revocation of grants,
  keys and assigned tasks.

App:

- The switcher lists own families, then "Families that share with you"
  (labelled "You see only what they share with you"). The family chip shows
  an eye icon when a guest family is open.
- The app opens in the user's own family by default, falling back to a guest
  family only if the user has none.
- In a guest family, home shows the shared records (opened read-only), and
  the app does not request the family's people, tasks, plans or links. Adding
  records is blocked with an explanation.

## Consequences

- **Privacy:** being put on a family's people list now reveals that family's
  name to the person, even before anything is shared. Anyone can add any
  email (rate-limited to 30 per hour), so a stranger could make a family name
  appear in someone's switcher. If this is unwanted, list a guest family only
  once it has shared at least one record with the user. That is a
  one-condition change in `list_families`.
- No schema change. No change to encryption: guests still decrypt only the
  field keys that were re-wrapped for them.

## Verification

- Backend `tests/test_guest_family.py`: guest listing, shared-only records
  and fields, members-only endpoints still 404, no record creation,
  ordering and de-duplication with membership, strangers and removed people
  see nothing.
- App `test/guest_family_test.dart`: default family, guest loading requests
  only records, `createRecord` refused, switcher section, guest home.

## Rollback

Revert `list_families` to memberships only and `list_records` to
`require_membership`. The app treats an absent "guest" role as before.
