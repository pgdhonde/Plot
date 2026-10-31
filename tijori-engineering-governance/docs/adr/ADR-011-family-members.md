# ADR-011: Family members can add and share their own records

- Status: Accepted by product owner (2026-10-31) — pending independent security review
- Risk: **HIGH RISK** (who can create and see records in a family)
- Date: 2026-10-31
- Owners: Tijori engineering
- Related: ADR-003 (guest families), ADR-007 (confirming people), model A (sharing grants access)

## Context

Adding someone to a family's People list made them only a **guest**
(ADR-003): they saw what was shared with them and could add nothing.
Families need every member to keep their own records in the family and
share them with the others.

## Decision

1. **A person added as *Family member* is a member** of that family (role
   "member"), as long as their Tijori account uses that email. This is worked
   out live from the People list, so removing someone or changing them to
   *Trusted contact* takes effect at once. **Trusted contacts stay guests.**
2. **Members add their own records** to the family. Each record is **private
   to its owner** until shared (model A): the family's owner can't see a
   member's records unless they are shared, and vice versa.
3. **Who can be shared with:** the family's **owner** — anyone on the People
   list; **other members** — only the family's **members**, including the
   owner, not the owner's trusted contacts. (Decision 1a.)
4. **Only the owner manages the People list** — adding or removing people and
   private notes. (Decision 2a.) Members see the family's members, including
   the owner, but not the owner's trusted contacts.
5. **Other family features** (tasks, plans, check-ins, readiness) work for
   members as for the owner, each on their own records; check-ins stay per
   person. (Decision 3a.)
6. **Removing a member deletes the records they added to that family,**
   permanently. (Decision 4c.) The owner is warned with the count before
   removing; members are told, when adding a record there, that it would be
   deleted if they were removed.
7. **Viewers and guests can't create records** — closing an earlier gap
   where any role could.

## Security

- **No change to encryption.** A member's records are encrypted with the
  member's own keys; sharing re-wraps keys on the sharer's device, with the
  same "Confirm it's really…" checks (ADR-007).
- **The server decides who is a member** from its own data, never from what
  the app sends.
- **Risk:** the owner can delete a member's data by removing them. Accepted
  product decision, with warnings on both sides.

## Verification

- Backend: `tests/test_family_members.py` — member vs guest roles; a member's
  records private to them; sharing with the owner and members only; only the
  owner manages people; removal deletes a member's records and nothing else.
- App: member view of People (no adding or removing), the owner's removal
  warning, no "Add a person" for members, the member notice on Add record.

## Rollback

Revert the change. Members become guests again; records they added stay in
the database but their owners can't open them until membership is restored.
