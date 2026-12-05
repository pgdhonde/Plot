# ADR-018: Plans, trial and payments
Status: Proposed | Date: 2026-12-03 | Owners: Pournima | Reviewers: Pournima (product owner); independent security review pending

**HIGH RISK:** adds payments (Google Play Billing) and deletes user data
when a plan shrinks. Tijori cannot read or restore vault data, so a deletion
can never be undone.

## Context
Tijori is live on Google Play (India only) with no paid plans. The product
owner set four yearly plans, a 2-month trial and limits per plan (pricing
sheet, 3 Dec 2026). Limits that a user goes over when their plan shrinks
lead to data being deleted, so the rules for warning, grace and deletion
are part of this decision.

## Decisions

### 1. Four yearly plans

| | Free | Base ₹99/yr | Premium ₹999/yr | Super Premium ₹4,999/yr |
|---|---|---|---|---|
| Categories | Bank accounts, Insurance, Properties | + Friends, Relatives, Investments, Utilities & bills, Documents vault | + Pets, Recipes, Health records, Employment, Loans, Caution contacts, Emergency, IDs & certificates, Wills, Education, Income tax, Jewellery, Legal documents, Important contacts | + Paintings & collectibles, Business & ownership, Traditions, Vehicles, Private family instructions, Digital assets, Crypto, Photos & memories, Legal evidence, Service providers |
| Records per category | 3 | no limit | no limit | no limit |
| Family members | 2 | 4 | 6 | 8 |
| Families | 1 | 1 | 2 | 4 |
| Trusted contacts | 3 | 3 | 10 | 20 |
| Total storage | none | 100 MB | 1 GB | 2 GB |
| Document upload | no | yes | yes | yes |
| Reminders per category | 0 | 3 | 10 | 20 |
| Tags per category | 0 | 0 | 5 | 10 |
| Voice entries | no | no | yes | yes |
| Search | no | no | yes | yes |
| Interlinking (link a record to related records) | no | no | up to 5 categories | unlimited |
| Print PDF | no | yes | yes | yes |
| Family map | yes | yes | yes | yes |

Each plan includes the categories of the plans below it. Categories hidden
by feature switches follow the category they belong with (Savings with Bank
accounts; Medical history, shown inside Health records, with Health records).

### 2. Trial
New accounts get **Premium for 2 months**, but with only **2 family members,
3 trusted contacts and 300 MB of storage**. One trial per account. Signup shows the trial
notice (decision 9) before the first email code is sent; the user's
acknowledgement is recorded in the consent ledger (ADR-015).

### 3. The server enforces the limits
**A family's limits come from its owner's plan.** A member adding records to
someone's family uses that owner's plan, not their own. Every account has
its own plan (and its own trial), including invited members.

The server checks every create, edit and upload: category, records per
category (per family), storage (all the families the owner owns together),
families owned, and family members and trusted contacts (per family).
**Reminders and tags are inside encrypted data**, so the server can't count
them without reading content; their limits are checked by the app only. Over a limit → `402` with
`{"error": "plan_limit", "limit": "<name>"}`; the app shows an upgrade sheet.
The app's own checks are for display only. The server already knows each
record's category and each file's size, so **no encryption change is
needed** and no content is read.

### 4. When a plan shrinks
This covers the trial ending, a paid plan not renewing, a refund, an
account hold, and a voluntary move to a lower plan.

- **Reminders:** 7, 3 and 1 days before the trial ends or a renewal is
  due, by push and email. Each one asks the user to **subscribe** (a
  **Subscribe** button opening the Play purchase) and **warns what will be
  deleted**, e.g. "If you don't subscribe by 12 Mar, 37 records in 9
  categories and 180 MB of documents will be permanently deleted." The
  counts compare against the plan the account is moving to and include
  only what is over its limits. Counts only; never record titles or
  content in email or push.
- **Voluntary downgrade:** before a lower plan is bought in the app, a
  warning screen lists exactly which categories, how many records and how
  much storage will be deleted; the user must confirm. A cancellation made
  inside Google Play can't be intercepted; the reminders cover it.
- **Grace period: 30 days.** Grace starts only from a confirmed end: the
  trial's own end date, or Google reporting that a Play subscription has
  expired, been refunded or put on hold (Play's own 7-day payment grace
  comes first). The account's plan record gets the state `grace` and a
  deletion date. Records and files outside the new plan become
  **view-only**: they can be opened, downloaded and deleted, not added to
  or edited. The app marks them view-only, and a banner shows the
  deletion date.
- **Notices when grace starts** (counts only):
  - the family owner;
  - family members whose records are affected;
  - people a to-be-deleted record is shared with.
- **Reminders before deletion:** 7 and 1 days before the deletion date, by
  push and email; each once, and sent late rather than never if a day's
  run was missed.
- **Choosing what to keep:** during the grace period, **only the family
  owner** picks which records to keep, **only from the categories the new
  plan includes**, up to its limits (e.g. on Free, up to 3 each from Bank
  accounts, Insurance and Properties). Records in categories the plan
  doesn't include cannot be kept. If the owner doesn't pick, the
  **oldest** records are kept. The server checks every choice against the
  plan and only ever sees record ids.
- **Documents:**
  - On a plan with storage (e.g. Base, 100 MB), the owner also picks which
    documents to keep, up to the plan's storage. If they don't pick, the
    oldest are kept.
  - **Free has no storage, so every uploaded document is deleted,
    including those on kept records.**
- **Families and people are never deleted.** Over a limit, nothing new can
  be added. Each family keeps its own record limits.
- **Deletion:** a daily server job (`python -m app.cli plan-upkeep`, run
  alongside `partner-upkeep`) deletes the records and files still outside
  the plan after the grace period.
  - Before deleting, it checks the plan again.
  - **Play accounts:** the server keeps only fingerprints of purchase
    tokens, so it can't ask Google itself. An account with Play
    subscriptions is deleted only when every one of them is in a final
    state as Google last reported it (expired, cancelled before payment, or
    replaced). Anything else (on hold, paused, in Play's payment grace, or
    not yet updated) is skipped until Google's notifications or the app's
    restore update it. (Approved 6 Dec 2026.)
  - It waits until the reminder 1 day before the deletion date has gone
    out, at least 20 hours earlier. If the daily job missed a day, the
    reminder goes out late and deletion waits.
  - Each account is deleted in its own transaction, using the same code as
    account deletion.
  - It writes an audit entry with counts only and sends a final notice.
- **The setting `TIJORI_PLAN_DELETION`:**
  - `off` is the default;
  - `dry_run` counts and logs what would be deleted;
  - `on` deletes.
- **Stop switch:** if a run would affect more than 5% of accounts with a
  plan, or more than 2,000 records, the job deletes nothing and raises an
  alert.
- **Subscribing at any time during the grace period cancels the deletion.**

### 5. Download my data
Account → Privacy gets a **Download my data** button, on Android and the
web. The app collects the records and documents the user can open,
decrypts them **on the device**, and saves a single **ZIP file**
containing a readable PDF of all record details plus the documents. The
server never sees the content in plain text. The ZIP uses the `archive`
package, which runs entirely on the device. The reminders, the downgrade
warning and the grace banner link to it.

### 6. Plan record
One record per account: plan, start, end, state (`trial`, `active`,
`grace`, `ended`), grace end date, the plan before grace, source (`play`
or `granted`) and the Play purchase token reference. Every change is written to the audit log.
Each person's own plan applies to their own account; joining someone's
family does not give a plan. The `source` field lets another payment
channel be added later without touching anyone's plan.

### 7. Payment channel: Google Play Billing only
Plans are bought in the Android app as **yearly Play subscriptions**;
Google keeps 15%. Prices are set in Play Console, not in the app.
- The server verifies every purchase with Google (Play Developer API)
  before changing a plan, and never trusts the app's word.
- Google's real-time developer notifications tell the server about
  renewals, cancellations, refunds and account holds.
- **Web (app.tijori.in):** a plan bought on Android applies there too. The
  web shows the same plan cards, but each button says **"Subscribe in the
  Android app"**; there is no payment page and no link to one.
- No Razorpay for now.

How it works (phase 2):
- Play subscription ids `tijori_base`, `tijori_premium`,
  `tijori_super_premium`, each one auto-renewing yearly base plan for
  India. Play's own payment grace period is 7 days, then account hold.
- The app passes Google an **account code** with each purchase
  (`obfuscatedAccountId`: an HMAC of the account id, not the id or
  email). The server accepts a purchase only if Google returns that code
  for the signed-in account, and a purchase can never move to another
  account. Purchase tokens are stored only as SHA-256 fingerprints.
- The server acknowledges each purchase it accepts; the app completes it
  only after the server has accepted it.
- Upgrades take effect at once and charge the prorated difference;
  downgrades take effect at renewal. The replaced subscription is marked
  `replaced`.
- Google's notifications are accepted only with a Google-signed token for
  our push subscription's audience and service account. They say only
  *which* subscription changed; its state is always fetched from Google.
- A Play plan is kept for 3 days past its expiry in case a renewal
  notification is late; the app also re-sends its subscriptions to the
  server at every start ("restore").
- Cancelling and changing the payment method happen in Google Play; the app
  explains where (Account → Your plan → Manage subscription).

Consequence: a user who only uses the web (or, later, iOS) cannot
subscribe. Accepted for launch (Play, India only).

### 8. Existing users
Accounts created before plans launch get **Super Premium for 1 year** from
the launch date (`source = granted`). After that, the normal rules apply,
including reminders, grace and deletion.

### 9. Signup trial notice
Versioned in the consent ledger as `trial-notice-1.0`. The registry holds
the hash of the exact text below with `[date]` in place of the date, which
the app fills in (`trialNoticeCanonical`). Required at signup only while
plans are enforced.

> **Your free trial: 2 months of Premium**
> You can use every Premium feature until **[date]**. After that, your
> account moves to the Free plan: Bank accounts, Insurance and Properties,
> up to 3 records each.
> Anything beyond the Free plan becomes view-only for 30 days, then it is
> **permanently deleted** unless you upgrade. We'll remind you before your
> trial ends, and you can download your data at any time.
> ☐ I understand

### 10. Plans page
One page, two layouts from the product owner's mockup: the phone layout on
Android (plan tiles, the chosen plan's card, key numbers, "Start with …")
and four cards with a detailed comparison on wide screens (the web). The
featured plan is marked **"Recommended"**, not "Most popular", which would be
a claim we have no data for. Artwork is our own illustration, not photos of
people. Account → **Your plan** opens it, and so does the upgrade sheet shown
when the server refuses something over a limit.

## Threats and safeguards
| Threat | Safeguard |
|---|---|
| A fake or replayed purchase unlocks a plan | Server-side verification with Google; purchase tokens are single-use per account; refunds and chargebacks put the account into grace |
| Data deleted by mistake | 30-day grace, reminders and a final notice; dry runs in staging; a test for every path into grace; per-run counts logged; the job stops if more than a set share of accounts would be affected in one run |
| A clock fault or Google outage triggers deletion | Grace starts only from a confirmed expiry; Play accounts wait until every subscription is in a final state Google reported; deletion waits for the final reminder to have gone out at least 20 hours earlier |
| A user is surprised by deletion | Signup notice, reminders with counts, downgrade warning, grace banner with date, Download my data |
| Limits bypassed by a modified app | Limits enforced by the server only |
| Deletion leaks what was deleted | Audit entries, email and push carry counts only |
| A family member, or someone sending forged requests, chooses what is kept | Only the family owner can choose; the server checks choices against the plan's limits |
| The deletion job runs too widely | The setting starts `off`; dry run first; stop switch at 5% of accounts or 2,000 records per run |
| The data download leaks content | It is built and decrypted on the device; nothing new is sent to the server |

## Privacy
- The privacy policy needs a **"Plans and payments"** section: what Google
  receives, the 30-day deletion rule, and how long billing records are kept
  (text drafted in chat first).
- Card and UPI details never reach Tijori.
- Play Console Data safety form updated for purchases.

## Not now
Birthday and Pending payment categories, custom attributes, a voice size
limit, a per-category plan, Razorpay, iOS.

## Phases
1. Plan record, server-side limits and the existing-user grant (no
   payments yet).
2. Play Billing, the trial notice, and reminders with the Subscribe button.
3. **3a:** grace period, the view-only mark, choosing what to keep, the
   downgrade warning, notices and Download my data (deletes nothing).
   **3b:** the deletion job behind `TIJORI_PLAN_DELETION` (separate
   independent review before release). Both must be live before the first
   trials end, 60 days after launch.

## Rollback
Phase 1 can be switched off (all accounts treated as Super Premium) without
data changes. Setting `TIJORI_PLAN_DELETION=off` stops deletion at once.
It starts `off` and becomes `on` in production only after the phase 3b
review and a production dry run. Phase 3a deletes nothing, and grace can
be cleared without data loss. Records already deleted can be restored only
from a database backup.
