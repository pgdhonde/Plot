# ADR-022: Permanent Tijori ID for every user, with pause
Status: Accepted | Date: 2026-12-10 | Owners: Pournima | Reviewers: Pournima (product owner)

Amends ADR-017 (the customer could replace or switch off their Tijori ID).

## Context
- Partners address a customer by their **Tijori ID**. Until now the
  customer had to create it themselves under Partners, and could replace it
  or switch it off. Many users had none, so partners couldn't reach them.
- The product owner wants every user to have a Tijori ID from signup, and
  it must not change.
- Partners need only the customer's **public** key, which is already
  stored. **Private keys are never stored on the server** (owner decision,
  10 Dec 2026). This ADR doesn't change that.

## Decision
1. **Created automatically.** Every account gets a Tijori ID when its
   encryption keys are registered at the end of signup (`/crypto/setup`,
   same transaction). The ID is random (Crockford base32, 50 bits) and holds
   no key or personal data.
2. **Permanent.** The user can't replace or delete it. "Replace" and
   "Turn off" are removed from the app, and the server never replaces an ID
   on a user's request.
3. **Pause instead of switch off.** "Pause partner requests" keeps the same
   ID. While paused, partners can't connect, fetch the key or send; they get
   the same answer as for an unknown ID. Deliveries already in the inbox
   stay visible and can be approved or rejected. Unpausing restores
   everything with the same ID.
4. **Existing users.** Anyone with a working ID keeps it. Anyone without
   one gets a new ID (one-time `backfill-tijori-ids`, plus on the next
   `GET /me/tijori-id`). Users who had deliberately switched theirs off get
   a new one that **starts paused**, respecting their earlier choice.
5. **Abuse handling.** Only Tijori support replaces an ID, at the user's
   request (`replace-tijori-id --email --confirm --reason`), recorded in the
   audit log. The old ID stops working at once; the pause setting carries
   over.
6. **Older app versions.** "Replace" (`POST /me/tijori-id`) returns the
   current ID unchanged; "Turn off" (`DELETE /me/tijori-id`) pauses.
7. **Connection required by default.** `TIJORI_PARTNER_CONNECTION_REQUIRED`
   now defaults to **on**: a partner must be accepted by the customer before
   it can fetch the key or deliver. An ID alone never lets a partner send.

## Data and code changes
- Database: new column `tijori_handles.paused` (boolean, default false),
  added by the existing add-column upgrade. Nothing deleted.
- Server: ID created in `/crypto/setup`; `POST /me/tijori-id` create-only;
  `PUT /me/tijori-id/pause`; `DELETE` maps to pause; partner routes treat a
  paused ID as unknown; operator commands `backfill-tijori-ids` and
  `replace-tijori-id`.
- App: Inbox and Partners show the ID with Copy and the pause switch
  (shared `TijoriIdPanel`). A Share button was left out: it needs a new
  package, which needs separate approval.

## Security and privacy
- Zero-knowledge unchanged: no private keys and no document access on the
  server.
- More users are reachable by default, hence decision 7 and customer
  approval of every delivery.
- IDs can't realistically be guessed (about 10^15 combinations) and
  partners are rate-limited.
- A permanent ID can't be escaped by replacing it; protection is pause,
  Block per partner, Report and support replacement.
- The privacy policy's Partners section needs one sentence about the
  automatic ID and pausing (wording agreed separately).

## Rollback
Revert the change. The `paused` column stays harmless; IDs created
meanwhile keep working. Setting `TIJORI_PARTNER_CONNECTION_REQUIRED=false`
restores the old delivery rule without a code change.

## Tests
New account gets an ID; replace returns the same ID; pause blocks key and
delivery like an unknown ID; unpause restores the same ID; old-app turn-off
pauses; backfill keeps existing IDs and creates paused IDs for users who
had switched off, and is safe to re-run; support replacement stops the old
ID and keeps the pause; connection required is the real default. App:
no Replace or Turn off; pausing calls the server and keeps the ID.
