# ADR-001: Family instructions, assignable tasks and task workflow

- Status: Proposed — implemented behind review (Phase B)
- Date: 2026-10-20
- Owners: Tijori engineering
- Related: `ZERO_KNOWLEDGE_CRYPTO_SPEC.md`, `DATABASE_DESIGN_STANDARDS.md`,
  `AUTHENTICATION_AUTHORIZATION_SPEC.md`, audit 2026-10-09

## Context

The family prototype (V19) adds a two-level model to every record:

1. **Instruction** — what the family wants done with the record ("Keep the
   Dadar house; do not sell without a recorded family discussion"), why, and a
   precaution.
2. **Steps** — tasks that carry out the instruction, each with an accountable
   family member, a helper, a due date, cross-category prerequisites, an
   evidence note and a family approval.

Tasks today (`activities`) are visible only to the record owner and have two
states (Open/Done). Contacts have no private details. Shares have an expiry
but no purpose. There is no daily check-in.

## Decision

### Data (all additive; no existing column changes meaning)

| Table | Change | Encrypted on device | Server-visible metadata |
|---|---|---|---|
| `record_instructions` (new) | one row per record | instruction, why, precaution, decision status | record, author, review date, timestamps |
| `activities` | `instruction_id`, `step_order`, `stage`, `assignee_user_id`, `helper_contact_id`, `requires_meta`, `reviewed_meta`, `evidence_ciphertext`/`evidence_crypto_id`, `approved_by`, `approved_at` | evidence note (title/notes already sealed) | stage, assignee, helper, prerequisite category ids |
| `family_contacts` | `details_ciphertext`, `details_crypto_id` | phone, notes, expected fee and days | — |
| `share_grants` | `purpose` (fixed code list) | — | purpose code |
| `checkin_answers` (new) | one per user, family, day | — | category id, answer code, follow-up task |

`activities.status` stays and is kept in step with `stage`
(`stage == done` ⇔ `status == Done`) so older clients keep working.

### Cryptography (no new primitives)

- Instruction and evidence payloads use the existing AES-256-GCM envelope
  (`Sealed`) with a fresh DEK, wrapped to the author's public key
  (`wrapped_deks`), exactly like activity content.
- **Assignment**: the owner's device re-wraps the task's content DEK (and the
  evidence DEK, if any) to the assignee's active public key and sends the
  wrapped DEKs. The server stores them as additional `wrapped_deks` rows. It
  never receives a plaintext DEK. Unassigning deletes the assignee's rows.
- No key material leaves the device in plaintext; no server-side decryption.

### Authorisation (Model A preserved)

- Instructions: readable and writable by the record owner only.
- A task is readable by the record owner and by its assignee (who must be an
  active member of the record's family). The assignee does **not** gain
  access to the record, its fields, attachments or other tasks.
- The assignee may move the stage up to `review` and add evidence. Only the
  record owner may approve (`done`), reopen, reassign or delete.
- For steps of an instruction, and tasks with prerequisites, approval
  requires an evidence note and every prerequisite category acknowledged;
  enforced server-side. Plain tasks can still be completed directly, so
  older clients keep working. Moving to `review` always needs evidence.
- Evidence must be wrapped for both the record owner and the assignee.
- Removing a contact unassigns their tasks on the family's records and
  deletes their wrapped keys; tasks naming them as helper lose the helper.
- Tasks carry the owner's and assignee's *public* keys so a device can wrap
  evidence for both without an extra lookup.

### Migration

The backend has no Alembic yet (gap noted in the 2026-10-09 audit).
`app/core/migrations.py` adds the new columns idempotently to existing
databases at start-up (`ALTER TABLE … ADD COLUMN`, all nullable or defaulted)
and provides `downgrade()` that drops them. New tables are created by
`create_all`. Moving to Alembic is a separate, dependency-approval change.

## Consequences

- New server-visible metadata: task stage, assignee and helper ids,
  prerequisite category ids, share purpose code, check-in answer codes.
  These reveal *that* a family member has a task and its progress, not its
  content. Accepted as necessary for assignment, reminders and approvals.
- Threat: a malicious server could withhold or reorder stage changes, or
  attach a forged evidence ciphertext. Mitigation: evidence and content are
  AEAD-sealed (forgery fails decryption); audit events record every stage
  change and approval. Residual: no AAD binding (audit item C2) — a server
  could swap ciphertexts between tasks of the same user. Tracked under C2.
- Rollback: `downgrade()` removes the columns and tables; older clients ignore
  them.
