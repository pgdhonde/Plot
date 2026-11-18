# ADR-015: Consent ledger
Status: Accepted (independent review and legal confirmation pending) | Date: 2026-11-18 | Owners: Pournima | Reviewers: Pournima (product owner)

Source: the product team's consent ledger document (attributes to collect,
steps 3–6, field meanings and the worked example), reviewed 2026-11-18.

## Context and security/data boundaries
Today `consent_ledger` stores who, purpose, notice version, action and time.
It is append-only by convention only, accepts any text, has no notice
fingerprint, and records no channel or app version. Signup consent is saved
after the account exists and retried later if that fails. Account deletion
removes the consent records. The product document asks for a full,
add-only evidence ledger. Consent data is account metadata, not encrypted
record content, so encryption is not affected.

## Options evaluated (including no change)
1. No change.
2. Validation only.
3. A full evidence ledger, per the product document. **Chosen.**

## Decision and rationale
1. **One table; rows are only ever added.** Each row holds:
   - `event_id`: unique ID.
   - `account_id`: internal account ID; never cleared.
   - `subject_code`: HMAC-SHA256(server secret, lower-cased email), a
     one-way code.
   - `purpose_id`: from the fixed list (point 2).
   - `action`: `granted`, `refused`, `withdrawn` or `superseded` (event
     type and action merged).
   - `notice_version` + `notice_hash`: the version shown and the SHA-256
     of its exact text.
   - `affirmative_action`: e.g. `ticked_checkbox`, `tapped_share`,
     `tapped_revoke`.
   - `data_categories`: what the consent covers.
   - `recipient_account_id` + `recipient_code`: sharing only; both kept.
   - `channel` + `app_version`: android / ios / web / windows, and the build.
   - `event_timestamp`: UTC.
   - `supersedes_event_id`: the previous event on the same purpose (and
     recipient).
   - `prev_hash` + `event_hash`: chain across the whole ledger; the first
     row starts from all zeros. The hash covers the IDs and the codes.
2. **Version 1 purposes.** Anything else is refused with 422.

   | Purpose | Notice | Recorded when |
   |---|---|---|
   | `privacy_notice` | privacy-1.0 | Signup, and agreeing to a newer version |
   | `terms` | none yet | Unused until the Terms document exists |
   | `age_18_plus` | privacy-1.0 | Signup |
   | `marketing_email` | privacy-1.0 | Signup; withdrawn or granted again in "Your consents" |
   | `sharing_grant` | share-review-1.0 | Every share of a record, and every revoke (`withdrawn`), with recipient and category |

3. **Notice registry.** The server knows each notice's current version and
   the hash of its text. An event whose version or hash doesn't match is
   refused, proving the exact wording shown. The app computes the hash from
   the text it displays.
4. **Save first, then let the user in.** At signup the consent events are
   written before the app moves on; if the write fails, the user stays on
   the screen with "Try again". The same applies to agreeing to a new notice
   version. Share and revoke events are written in the same database
   transaction as the share itself.
5. **Withdrawal is a new row** and takes effect at once. Marketing: no
   marketing email exists yet; any future sender must check the ledger
   first. Sharing: the revoke is already immediate. Background jobs check
   consent before each run.
6. **Account deletion does not touch the ledger.** Every row stays exactly
   as written, including `account_id` and `recipient_account_id`, to meet
   legal retention periods. `account_id` is an internal ID; once the account
   is gone it no longer points to an email or name, and `subject_code` lets
   the team prove a person's consent if they raise a dispute and give their
   email. Rows are removed only when the legal retention period ends
   (`TIJORI_CONSENT_RETENTION_YEARS`, value from the legal adviser), never
   because an account was deleted. `account_id` is a plain stored ID, not a
   foreign key to `users`.
7. **Protection.** A PostgreSQL trigger refuses every UPDATE, and every
   DELETE except rows older than the retention period.
   `verify_consent_chain` reports any break.
8. **Notice changes.** The team emails affected users.
   `python -m app.tools.consent_outdated` lists the accounts on an older
   version. "Your consents" shows "Updated: review and agree".
9. **App: Settings → Privacy → "Your consents".** Current status per
   purpose, dated history, active shares (link to manage them), marketing
   withdraw / grant again. The Privacy Notice and 18+ can only be withdrawn
   by deleting the account; the screen says so.

## Threats, mitigations and residual risk
- Edits through the app's own code: refused by the trigger, shown by the
  chain.
- Someone with full control of the database can disable the trigger; the
  chain shows the change but doesn't prevent it. Residual: no copy of the
  chain's latest fingerprint is kept outside the database (later step:
  copy it regularly to separate write-once storage).
- The HMAC secret leaking would let someone test guessed emails; it is kept
  with the other server secrets.

## Privacy and metadata exposure impact
Sharing rows record who shared which category with whom; the server already
knows this from the shares, and no record contents are involved. After
account deletion, rows hold only internal IDs and one-way codes, kept for
the legal retention period. No IP address or device ID is stored. The
Privacy Notice should say consent records are kept after account deletion
for that period (wording to be confirmed by the legal adviser).

## Compatibility, migration and recovery
New columns, the foreign key on `account_id` dropped, and a trigger.
Existing rows (test data) are converted and chained from zero. Older app
builds send no hash, channel or version: during a transition the server
accepts them as `channel=unknown` and flags them; their shares are still
recorded because the server writes those rows. **HIGH RISK:** schema change,
trigger, and changes to signup, sharing and account deletion.

## Performance, scalability and cost impact
One extra row per share or revoke, and one previous-hash lookup per event,
serialised with a lock (as the audit log).

## Tests, monitoring and rollback
Server: unknown purpose / version / hash refused; UPDATE and DELETE refused;
broken chain detected; share and revoke rows in the same transaction;
account deletion leaves the ledger unchanged; purge after retention;
outdated-version list. App: signup stays on the screen when the save fails;
"Your consents" status and history; withdraw marketing; review and agree.
Rollback: drop the trigger, leave the columns.

## Independent approvals and date
Pending: independent security review; DPDP retention period and evidence
format to be confirmed by the legal adviser.
