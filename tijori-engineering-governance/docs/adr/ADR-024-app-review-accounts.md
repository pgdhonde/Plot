# ADR-024: App Store review accounts with a fixed signup code
Status: Accepted (independent review pending) | Date: 2026-12-24 | Owners: Pournima | Reviewers: Pournima (product owner)

Risk class: HIGH (signup / auth on production).

## Context
- Apple reviews every iOS version (first release 1.0.0+35, then every
  update) and needs working access, or rejects the app (guideline 2.1).
- The reviewer can't sign up: signup sends codes to an email and an Indian
  mobile number they don't have.
- The reviewer can't use an account made on our phone either: the keys
  never leave the device that made them (owner decision: private keys are
  never stored on the server), so a new iPhone stops at "Unlock this
  device", which needs our phone or codes sent to our email and mobile.
- Deleting a demo account after approval cleans up, but doesn't get the
  reviewer in.

## Decision
1. **Review emails.** A short list of exact emails
   (`TIJORI_REVIEW_EMAILS`, e.g. `appreview1@tijori.in`, `appreview2@…`,
   `appreview3@…`) can sign up with **one fixed six-digit code**. Several
   emails, so a reviewer who reinstalls or uses a second device signs up
   again with the next one. They don't need to be real mailboxes.
2. **The code** is stored only as its SHA-256 in the app secret
   (`TIJORI_REVIEW_CODE_SHA256`). A six-digit code's hash is as good as the
   code, so it's kept as a secret, not in plain settings.
3. **End date.** `TIJORI_REVIEW_ACCOUNTS_UNTIL` (YYYY-MM-DD, India time, inclusive).
   After it, the emails behave like any other. Off unless all three
   settings are set and valid.
4. **Signup only.** For a review email: no email or SMS is sent (start and
   "Resend code"), the signup has no mobile step (as while SMS is off), and
   only the fixed code verifies the email. Unlocking a device, recovery,
   password reset and every other code are unchanged and never take it.
5. **Tries capped.** Every try of the fixed code, right or wrong, counts
   toward 30 per day across all review emails (restarting signup or
   "Resend code" resets the per-signup attempt limit, so this cap is what
   stops guessing).
6. **Review accounts reach only review accounts.** The reviewer makes two
   review accounts (one phone keeps each account's keys separately) and
   shares between them. A review account that tries anyone else gets
   "Review accounts can share only with the review accounts given in the
   App Review notes." This covers: recipient lookup and sharing, adding a
   family member, asking someone to confirm, task assignee lookup and
   assignment, and emergency access rules. It's checked on the email
   given, before anything is looked up, so it never tells whether a real
   email has an account. Partner firms are refused outright (no review
   firm exists): sharing with a firm and accepting a firm's connection.
   An account on the list stays limited whatever the date, until deleted.
   Real users are never affected, including when they share with a
   review account.
7. **Logged.** `auth.signup.review_started` and
   `auth.signup.review_code_used` go to the audit trail.
8. **No app change.** The reviewer types the code into the normal code
   box; iOS 1.0.0+35 works as built.

## Threat model
| # | Risk | Limit |
|---|---|---|
| 1 | The code leaks (review notes are seen by Apple staff) | Works only for the listed emails and until the end date; reaches test accounts only. Change it every submission. |
| 2 | The list matches more than intended (case, spaces, `+`, dots, look-alike letters) | Same trim + lowercase as every signup, then exact match; no wildcards. Tests cover the variants. |
| 3 | Left on after review | End date switches it off; uses are logged; the after-approval steps clear it. |
| 4 | Someone takes over a review account | Test data only; accounts deleted after approval. Device unlock and recovery still need real codes. |
| 5 | Abuse from a review account (cost, spam to real people) | Plan and upload limits apply; review accounts reach only each other and no firm (6). Any normal signup could already reach people, so this mainly keeps review traffic away from real users. |
| 6 | The code used against a real account | For any email not listed, signup is unchanged; tested. |
| 7 | Guessing the code | Hash compared in constant time; 30 tries a day in total (about 0.04% chance over a two-week review). |
| 8 | Someone exhausts the 30 tries to block the reviewer | Accepted: the reviewer waits a day or we change the emails. |
| 9 | Consent records belong to Apple's tester | Recorded normally; handled with the account under the deletion rules. |

The try cap is per server process (in memory). Production runs one task;
with more tasks it multiplies, and a restart resets it.

## Steps for a review
1. Make a new code and its hash (on your computer, never in chat).
2. Put the hash in the production app secret as `TIJORI_REVIEW_CODE_SHA256`.
3. Set `TIJORI_REVIEW_EMAILS` and `TIJORI_REVIEW_ACCOUNTS_UNTIL` in production
   `app_settings`; `terraform apply`.
4. Submit, with the emails and the code in App Review notes.
5. After approval: delete the review accounts, clear the emails and set
   the hash to "", `terraform apply`.

Rollback: clear `TIJORI_REVIEW_EMAILS`. The code then does nothing.

## Consequences
- Apple can test the real signup and the reviewer's device makes its own
  keys, as for any user.
- A fixed code exists for a few test accounts while a review is open;
  that's the accepted trade-off.
- Independent human review is required before this goes live, or its
  absence is recorded as an accepted risk.
