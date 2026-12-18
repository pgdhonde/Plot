# ADR-017: Partner app, partner server and Customer Portal
Status: Proposed | Date: 2026-12-02 | Owners: Pournima | Reviewers: Pournima (product owner); independent security and cryptography review pending

> Amended by ADR-021 (partners send fixed category and sub-type codes) and
> ADR-022 (every user gets a permanent Tijori ID at signup and can pause
> partner requests instead of replacing or turning off the ID; a partner
> must be accepted before it can send). Slice 3 (approved 2026-12-10) adds
> customer-to-partner sharing and partner requests with **one firm key**,
> ahead of the partner server and staff keys. Slice 4 (approved 2026-12-16)
> lets one **partner portal** act for many firms with one API key: each firm
> is its own partner, and shares are sealed to each of the firm's staff keys,
> which Tijori fetches from the portal.

**HIGH RISK:** outside firms get encrypted access to customer documents.
Adds a second app, a second server, a server-to-server link, new keys and
signatures, messaging, schema changes on both servers, and changes to
sharing and consent.

## Context and security/data boundaries
Today partners can only **send text fields** to a customer through the API
(`backend/app/api/deliveries.py`): the team creates the partner from the
command line (API key + allowed categories), the customer gives the partner
their Tijori ID, the partner encrypts with envelope **v1**, and the customer
accepts or rejects in the Inbox.

Missing: a partner app or login; files in deliveries; a customer–partner
connection (anyone holding a Tijori ID can send); document requests; partner
keys; messaging; DPDP rights requests; IP restrictions on the partner API
(gap analysis L5).

The product owner supplied a **Customer Portal mockup** (Overview, Partner
Requests, Shared Documents, Sharing Permissions, Privacy & Consent, Data
Principal Rights, Partner Contacts & Grievance) and decided:
- the partner side is a **separate Flutter app** (Android and web) with its
  **own server**, built by the Tijori team;
- anything a partner sends enters a vault category **only after the customer
  approves it**;
- **messaging is in version 1**.

The Tijori server holds only encrypted data, so **no partner can read
customer data from any server**. Everything sent to a partner is approved
and encrypted on the customer's device; everything a partner sends is
encrypted on the partner's device.

## Options evaluated (including no change)
**Access model**
1. No change. Rejected: firms need an app and need to request documents.
2. Partners read data through an API, or a server decrypts for them.
   Rejected: breaks zero-knowledge.
3. One firm key for all staff. Rejected: any staff member could open
   everything; one compromised device exposes the whole firm.
4. Per-staff keys only. Rejected: every staff change would need the
   customer.
5. **Team keys per service, plus named-staff keys, signed by the firm key.
   Chosen.** Matches the mockup's "assigned team" and "named professional"
   scopes; reuses existing cryptography (X25519, HKDF-SHA256, AES-256-GCM,
   Ed25519; ADR-005/007/013).

**Deployment**
- A. Partner app on the Tijori server. Fewer moving parts; not chosen by
  the product owner.
- B. **Partner app with its own partner server. Chosen.** Keeps firm and
  staff management, partner logins and partner operations apart from
  customer infrastructure. Extra risks handled in decisions 2 and 3.

## Decision and rationale

### 1. Architecture
```
Customer app ──► TIJORI SERVER ◄── server-to-server link ──► PARTNER SERVER ◄── Partner app
(Android + app.tijori.in)                                                       (Android + partners.tijori.in)
```
- **Customer app** (existing): gains the **Partners** section (Customer
  Portal, decision 10).
- **Partner app** ("Tijori Partner"): second Flutter app, Android and web
  (**partners.tijori.in**); own Play listing (`ai.tijori.partner`), Data
  safety form and privacy policy section.
- **Partner server** (**partner-api.tijori.in**): separate backend,
  database, secrets and encrypted backups.
- **Shared Dart encryption package**: the **only** encryption code in both
  apps. Envelope **v2** for all new data, plus Ed25519 signatures. Test
  vectors (Dart and Python) run in CI for both apps and both servers. Any
  change to the envelope needs an ADR. The customer app keeps **reading**
  v1 so existing deliveries still open.

| Lives on the **Tijori server** (source of truth) | Lives on the **Partner server** |
|---|---|
| Customer accounts, keys, Tijori IDs | Firms, staff, roles, teams |
| Connections, consent ledger, shares, wrapped keys | Staff login, TOTP, sessions, approved devices |
| Deliveries, requests, messages, rights requests (sealed) | Firm verification records (PAN, GST, ICAI / ARN / Bar Council / IRDAI) |
| Public keys + signatures of firms, teams, staff | Wrapped copies of team keys for staff devices |
| Customer-facing access log | Staff work lists (Tijori references only, no content) |

The partner server **never stores** wrapped document keys, document or
message ciphertext, or plaintext; it **streams** them between the partner
app and the Tijori server.

### 2. Server-to-server link
- Partner server → Tijori: **mTLS** (both sides present certificates) +
  **IP allowlist** on Tijori + short-lived signed tokens. Secrets only in
  each server's secret settings; rotated every 90 days; separate staging and
  live credentials.
- Tijori → partner server: **signed webhooks** (HMAC, timestamp, replay
  check) carrying **IDs only**. The partner server fetches details itself
  and sends staff push notifications **without content**.
- Tijori rate-limits the partner server. The customer app works fully if
  the partner server is down.

### 3. Signed staff actions
- Each staff member has, on their device, an **X25519 key** (to open shared
  items) and an **Ed25519 signing key**. Both public keys are **signed by the
  firm key** and registered on Tijori.
- **Every partner action** (connect, send, request, message, fetch,
  download, team change) is **signed on the staff device and verified by
  Tijori** against the firm-signed staff key. The partner server's
  credential alone cannot perform any action, so a compromised partner
  server cannot forge actions or act for another firm.
- Tijori also checks on every call that the staff member belongs to the
  firm and the firm to the connection.

### 4. Firms, staff and onboarding
- A **firm** has **staff** (`admin` / `staff`) grouped into **service teams**
  (Tax, Investments, Insurance, Legal…).
- Login on the partner app: email + password + **required TOTP**; 30 minutes
  idle / 12 hours maximum; each new device or browser approved by a firm
  admin with a **6-digit code** comparison; app lock (ADR-009) on Android.
- **Partner and customer accounts are always separate**, even with the same
  email. Partner tokens cannot call customer routes and vice versa.
- Onboarding: the firm applies in the partner app (name, kind, PAN, GST,
  professional ID) → the Tijori team **verifies by hand** and approves
  (audited) → the firm admin accepts the **Partner Agreement** (consent
  ledger purpose `partner_agreement`) → the firm publishes its **privacy and
  grievance contacts** for customers.
- Categories by firm kind (a firm may only send to or request these):

  | Kind | Categories |
  |---|---|
  | CA | Income tax, Investments, Bank accounts, Savings & deposits, Business & ownership, IDs & certificates, Loans |
  | MFD | Investments, Insurance, IDs & certificates, Bank accounts |
  | Insurance planner | Insurance, Health records, IDs & certificates |
  | Lawyer | Legal documents, Legal evidence, Wills & succession, Properties |
  | Builder (existing API partners) | Properties, Legal documents |
  | Investment adviser | Investments, Savings & deposits, Insurance, Bank accounts, IDs & certificates |
  | Wealth manager | Investments, Savings & deposits, Insurance, Bank accounts, Properties, Income tax, IDs & certificates |
  | Family office | Investments, Savings & deposits, Insurance, Bank accounts, Properties, Business & ownership, Income tax, Wills & succession, Legal documents, IDs & certificates |
  | Bank | Bank accounts, Savings & deposits, Loans, IDs & certificates |
  | NBFC | Loans, Bank accounts, Properties, Vehicles, IDs & certificates |
  | Estate agent | Properties, IDs & certificates |
  | Builder / property consultant | Properties, Legal documents, IDs & certificates |
  | Professional service provider | Legal documents, Business & ownership, IDs & certificates |
  | Corporate / HR | Employment & career, Insurance, IDs & certificates |
  | Residential society | Properties, Utilities & bills, Vehicles, IDs & certificates |

  The ten kinds from Investment adviser down were added by the product owner
  on 2026-12-18 for firms behind a partner portal. Referral and affinity
  partners are not firm kinds: they bring people to Tijori and don't
  exchange documents.

### 5. Keys
- **Firm key** (Ed25519, signing only): created on the first admin's device;
  copies wrapped only to admin devices; signs team keys and staff keys.
- **Team keys** (X25519): one per service team, wrapped to each member's
  device. The **firm admin adds or removes members without involving the
  customer**. Removing a member **changes the team key**; an admin device
  re-wraps existing items to the new key.
- **Named-staff keys** (X25519): for "named professional only" shares.
  Nobody else in the firm can open these, admins included.
- Recovery: firm recovery codes (as ADR-006) and a personal recovery code
  per staff member.
- Storage: Android Keystore-backed secure storage; on the web build,
  browser storage with non-exportable keys where supported.
- **Customer trust:** at connection the customer app **pins the firm key**
  and shows its **6-digit fingerprint**, which the customer may confirm with
  the firm ("Key confirmed"). After that it accepts only team and staff keys
  **signed by the pinned firm key**. A firm key change stops sharing until
  the customer reviews it.
- **Partner trust:** the partner app pins the **customer's key** at
  connection, shows its fingerprint, and checks it on every send.

### 6. Customer–partner connection
1. A staff member enters the customer's Tijori ID, or shows a QR code or
   link.
2. The customer sees "**ABC & Co. (CA, verified by Tijori)** wants to
   connect", the categories it may use and its fingerprint: **Accept /
   Decline / Block**.
3. On accept: Tijori creates the connection, records `partner_connection` =
   granted, and both sides pin keys.
4. **Without a connection a firm cannot send, request or message.** Each
   firm is a **separate connection and consent**; a firm can never pass a
   customer's documents to another firm through Tijori.
5. **Disconnect** ends everything at once (`withdrawn`).

### 7. Partner sends documents → Received documents (approval required)
- A delivery holds **fields and files** (10 MB per file), sealed on the
  staff device to the customer's account key (v2), with a suggested
  **category**, **family** and optionally the **family member** it is for.
- **Nothing enters the vault until the customer approves.** Until then it
  waits in **Received documents**: firm, staff member, title, file count,
  suggested category, date. **Preview** (decrypted on the device), then
  **Approve** (choose or confirm family and category, within the firm
  kind's categories) or **Reject**.
- **The account holder the item is addressed to approves**, including items
  for a family member.
- On approval the device saves it as a normal record, re-wraps it to the
  customer's own keys, and Tijori erases the received copy.
- Not acted on in **30 days**: erased; the firm is told it expired.
- Counts toward the customer's storage **only after approval**.
- Readable by the server: firm, category, time, file count, `title_meta`.
  The partner app warns: "Visible to Tijori; no names or numbers."

### 8. Partner requests documents → Partner Requests
1. A staff member creates a request: items (e.g. "Form 16 FY 2025-26", each
   with a suggested category), the family member it is for, **purpose**
   (`itr_filing`, `investment_review`, `insurance_servicing`, `kyc`,
   `loan_application`, `legal_matter`, `other` + text), **specific reason**,
   **due date**, **access period** (7, 30 or 90 days), **scope** (a service
   team or a named staff member), and the **firm's privacy notice** (what,
   why, who, protection). Item names, reason and notes are **sealed to the
   customer's key**; the server sees only purpose code, counts, categories
   and dates.
2. The customer, per item: **chooses an existing record** (selecting fields
   and files), **uploads new** (saved into the vault in the suggested
   category first, then shared), or **declines** the item. Optional note to
   the firm.
3. **Review screen** (notice `partner-share-1.0`): exactly what, to whom,
   why, until when; required tick "I have reviewed the purpose and privacy
   notice"; warning **"ABC & Co. can download copies. Revoking stops access
   in Tijori but can't delete copies already downloaded."**
4. On approval the customer's device re-wraps the chosen keys to the
   **signed team or staff key** (ADR-013 function). Tijori stores the share
   and wrapped keys and records `partner_share` = granted (firm, scope,
   purpose, categories, expiry) **in one transaction**; the firm is
   notified.
5. Fetching: the partner app requests (signed) → the partner server streams
   from Tijori **without storing** → the app decrypts. Shown in the
   **protected viewer**; **download** allowed and logged.
6. Unanswered requests expire 30 days after the due date.

### 9. Messages, grievances and rights requests (version 1)
- **Customer ↔ firm threads**: general, service query, privacy concern,
  **formal grievance**, sharing/access concern; can link to a request or
  shared document.
- **End-to-end encrypted**: each message has its own DEK, wrapped to the
  customer, the firm's team key (or named staff key) and the sender. Stored
  on Tijori; streamed by the partner server.
- **Messages to Tijori** (privacy and grievance contact) **are readable by
  the Tijori team**; the form says so. They go to the Grievance Officer's
  queue.
- Every thread has a reference (MSG-xxxxxx) and status (Sent, Received,
  Responded, Resolved). Formal grievances show the firm's grievance contact
  and the DPDP response period (to be confirmed by the legal adviser).
- **Data Principal rights**: Access, Correction, Erasure, Withdraw consent,
  Nomination. Each request has a reference (DP-xxxxxx) and is addressed to
  **Tijori** (account and vault; Grievance Officer queue, readable by
  Tijori) or **a connected firm** (data that firm received; encrypted
  thread; the firm handles it as an **independent data fiduciary**).
  "Withdraw consent" links straight to revoking the share or connection, or
  to marketing withdrawal.
- Limits: 20 messages per day per customer per firm; Block and Report apply.

### 10. Customer Portal (customer app)
Web (app.tijori.in): menu entry **Partners**, laid out as the mockup.

| Tab | Contents |
|---|---|
| **Overview** | Counts (requests waiting, received waiting, shared, active permissions); service tiles; recent activity |
| **Received documents** | Deliveries waiting for approval; preview; Approve into a category, or Reject; history |
| **Partner Requests** | Waiting requests; review and respond; history |
| **Shared Documents** | What was shared, with which team or person, scope, expiry; **Revoke**; access log ("opened / downloaded by Priya, 3 Dec 10:42", from Tijori's own log) |
| **Sharing Permissions** | Per firm: **team access on/off** (off = Tijori stops serving at once; revoke deletes the wrapped keys), named-staff shares, expiry; connected firms with Disconnect and Block |
| **Privacy & Consent** | Partner notices; communication preferences (linked to "Your consents") |
| **Data Principal Rights** | Request form and history |
| **Partner Contacts & Grievance** | Firm directory (people, contacts, privacy and grievance contacts); messages and grievances |

- Phone: More → **Partners**, same sections as a list; badges on Received
  documents and Partner Requests; push notifications without content.
- Service categories map to vault categories: Tax & Compliance → Income
  tax; KYC & Account Maintenance → IDs & certificates; Banking → Bank
  accounts, Savings & deposits; Investments, Insurance and Property → the
  same-named categories; Other Records → any category the firm kind allows.
- Shares go to a firm's **team** or a **named staff member**; another firm
  is always a separate connection.

### 11. Abuse controls and existing API partners
- Per firm: connection requests per day, 5 open requests per customer, 20
  items per request, message limits.
- Customer: Block, Report. Tijori: suspend a firm (all access stops at once,
  enforced by Tijori).
- Existing builder API: kept, send only, moved to v2, IP-restricted (closes
  L5), connection required after a notice period. **No new public API**
  until phase 3.

### 12. Propagation and consistency
- **Access and revocation are decided only by Tijori**, so they work even
  if the partner server is offline.
- Customer account deletion: connections revoked; wrapped keys, received
  items, requests and threads deleted on Tijori; webhook to the partner
  server, which deletes its references and confirms. Consent rows kept
  (ADR-015).
- Firm closure or suspension: Tijori deletes the firm's wrapped keys and
  notifies customers.
- **Daily consistency check** compares connections, firms and staff on both
  servers and alerts on any difference.

## Threats, mitigations and residual risk
| Threat | Mitigation | Residual |
|---|---|---|
| Partner server compromised | Stores no keys, ciphertext or plaintext; staff actions signed and verified by Tijori; firm re-checked by Tijori | **Metadata**: firms, staff, verification records, which Tijori IDs each firm serves |
| Server-to-server credential leaked | Useless without staff signatures; mTLS; IP allowlist; 90-day rotation | — |
| Forged or replayed webhook | HMAC, timestamp, replay check, IDs only | — |
| Server swaps a public key | Firm key pinned by the customer; staff/team keys must carry the firm's signature; customer key pinned by the partner app | Customers who never confirm the fingerprint trust the first connection |
| Staff account takeover | TOTP, device approval with 6-digit code, app lock, short sessions, access log visible to the customer | A stolen approved device opens that person's items until removed |
| Cross-firm data access (bug) | Firm filter on every partner-server query; Tijori checks firm membership and connection on every call; tests | — |
| Partner/customer tokens confused | Separate accounts and token types checked on every route; tests | — |
| Firm misuses or keeps documents | Purpose, scope, expiry, download log, Partner Agreement | **Downloaded copies cannot be taken back**; shown before approval |
| Malicious code in the partner web build | Own address, strict CSP, no third-party scripts, pinned dependencies, protected build pipeline | Could use keys while the page is open |
| Envelope mismatch or version drift | One shared Dart package; test vectors in CI on both apps and servers; version marker | — |
| The two servers drift apart | Tijori decides access; deletion webhooks with confirmation; daily check | Short gaps until the check runs (metadata only) |
| Staff member leaves | Remove device, change team key, re-wrap | Keeps what was already opened or downloaded |
| Fake firm | Hand verification, verified badge, Report, suspend | Wrong verification; Partner Agreement as backstop |
| Spam / harassment | Connection required, limits, Block, Report | — |

## Privacy and metadata exposure impact
- **Tijori server can see:** which customer is connected to which firm; team
  or staff scope; request purpose codes, counts, categories and dates;
  delivery `title_meta`; message participants, types and times; fetch and
  download log; **messages and rights requests sent to Tijori** (readable).
- **Partner server can see:** firm, staff and team data, verification
  records, staff logins, and which Tijori IDs each firm works with.
- **Neither server can see:** documents, file names, request item names,
  reasons, notes, or messages to firms.
- **DPDP roles:** firms are **independent data fiduciaries** for what they
  receive. Tijori (Strategy Shastra Innovations Pvt Ltd) runs both servers
  and records consent; the internal split between the two servers is
  documented.
- **Needs:** Privacy Policy and Terms sections for partners; a privacy
  policy for the partner app; the Partner Agreement; new consent purposes
  `partner_agreement`, `partner_connection`, `partner_share`; grievance
  response period from the legal adviser.

## Compatibility, migration and recovery
- **New on Tijori:** `partner_firms` (extends `partners`),
  `partner_public_keys`, `partner_key_signatures`, `partner_connections`,
  `partner_requests`, `partner_request_items`, `partner_shares`,
  `partner_share_wraps`, `partner_access_log`, `delivery_attachments`,
  `message_threads`, `messages`, `message_wraps`, `rights_requests`,
  `server_link_credentials`. `partner_deliveries` kept.
- **New partner server:** `firms`, `staff`, `teams`, `team_members`,
  `devices`, `team_key_wraps`, `firm_key_wraps`, `sessions`, `totp_secrets`
  (encrypted), `verifications`, `webhook_events`.
- Older customer app builds have no Partners section: Tijori holds back
  requests and messages until a supported build connects (`app_version`);
  the partner app shows "waiting for the customer to update the app".
- Existing API partners move to firms and v2 after notice.
- Recovery: firm and staff recovery codes. If the partner server is lost,
  customers keep everything; firms re-enrol devices from recovery codes.
- **HIGH RISK** throughout; each phase has its own feature switch on both
  servers.

## Performance, scalability and cost impact
- New: one Render web service and one database for the partner server, plus
  the web build at partners.tijori.in. Roughly the current backend's monthly
  cost; check Render's current prices.
- Delivered files are new storage on Tijori; shares reuse wrapped keys, not
  file copies. Streaming through the partner server doubles transfer for
  fetched documents.
- Partner login codes and notifications add to Gmail SMTP's daily limit; a
  transactional email provider will be needed as firms grow.

## Tests, monitoring and rollback
- **Encryption package:** test vectors (Dart and Python) for v2 sealing
  (fields and files), re-wrapping to team and staff keys, firm signatures on
  keys, staff action signatures, message encryption.
- **Tijori server:** no connection → 403; category outside the firm kind
  refused; unsigned, wrongly signed or replayed staff action refused; a
  firm-A staff key cannot act for firm B; expired, revoked or paused share →
  no wrapped keys; revoke and consent row in one transaction; suspended firm
  refused; limits; access log; deletion clean-up; received items erased
  after 30 days; partner tokens refused on customer routes and vice versa.
- **Partner server:** firm separation on every route; TOTP; device approval;
  team add/remove with key change and re-wrap; webhook signature, timestamp
  and replay checks; **CI check that no ciphertext, wrapped keys or request
  bodies appear in its database or logs**.
- **Cross-server:** revocation honoured with the partner server offline;
  deletion propagation and confirmation; daily check detects a planted
  difference.
- **Customer app:** connect, decline, block; Received documents preview,
  approve into category, reject; request responses (existing, upload new,
  decline); review wording; revoke; team on/off; messages; rights requests;
  key-change prompt.
- **Partner app:** onboarding, login, connect, send with files, request,
  protected viewer, logged download, messages.
- **Monitoring:** alerts on failed partner signatures, `partner.auth_failed`
  spikes, unusual downloads per firm, suspended-firm attempts, webhook
  failures, consistency-check differences, message volume spikes.
- **Rollback:** feature switch per phase on both servers; partner routes
  return 404; data kept.

## Phases
1. **Foundation, Received documents and messages:** partner server and
   partner app (onboarding, verification, TOTP, devices, teams, firm and
   staff keys with signatures); server-to-server link; connection;
   deliveries with files (v2); **Received documents** with approval;
   messages and grievances; rights requests; Customer Portal shell
   (Overview, Received documents, Contacts & Grievance, Rights, Privacy).
2. **Requests and sharing:** Partner Requests, Shared Documents, Sharing
   Permissions, re-wrapping to team and staff keys, access log, expiry and
   revoke. **Starts only after the independent cryptography review.**
3. **API integrations and partner billing:** builder API migration, any
   public API on demand, partner pricing (links to the pricing ADR).

## Slice 2: customer side without firm keys (approved 2026-12-07)
**Why now:** the partner server and firm keys aren't ready, but most of the
customer side doesn't need them. This slice builds only those parts. **Not
in this slice:** firm key fingerprints and pinning (decision 5), messages
and rights requests to firms (decision 9), and Partner Requests, sharing and
Shared Documents (decision 8, phase 2). These wait for firm keys and the
independent cryptography review. Nothing in this slice sends customer data
to a firm.

**Risk:** no change to encryption, keys or the vault. It adds personal data
**readable by Tijori** (messages and rights requests to Tijori, firm
reports), so the Privacy Policy and Play Data safety (Other in-app messages)
are updated before it is switched on in production.

**Built:**
1. **Customer Portal:** web tabs (Overview, Received documents, Privacy &
   Consent, Your rights, Contacts & Grievance); on the phone, More →
   Partners as a list with badges.
2. **Received documents:** optional `sent_by` (staff name, readable by the
   server, shown as "Name given by the firm"); optional `for_person` (sealed
   to the customer, used to suggest a family member); **12 months of
   history**, metadata only.
3. **Firm directory:** contact, privacy and grievance details entered by the
   Tijori team (`update-partner`), shown as "Details given by the firm".
4. **Report a firm:** reason and optional note, audited, Grievance Officer
   alerted; optional Block in the same step; suspension via
   `revoke-partner`.
5. **Messages to Tijori:** general, privacy concern, formal grievance,
   problem with a firm. MSG-xxxxxx reference and status; the one-month
   response time; warning that Tijori's team can read them; 10 new threads
   per day per account. Handled with `support-*` commands; the Grievance
   Officer's email alert carries **only the reference and type**.
6. **Your rights** (to Tijori): each right first links to its self-service
   screen; otherwise a request with a DP-xxxxxx reference. **Nomination is
   request-only** until a nomination feature exists (it needs a legal
   process for death and incapacity). Requests to firms wait for decision 9.
7. **Privacy & Consent:** the partner decisions from the consent ledger,
   with links to Your consents.

**Switches:** partner parts use `TIJORI_PARTNER_API` and the app's
`TIJORI_PARTNERS`; messages and rights use the new **`TIJORI_SUPPORT`**
(off|on) and also appear under More → Privacy & Data Controls for every
customer. All are off in production.

**Schema:** new tables `support_threads`, `support_messages`,
`rights_requests`, `partner_reports`; new columns on `partners` (contacts)
and `partner_deliveries` (`sent_by`, `for_person`).

**Retention:** on account deletion, formal grievances and rights requests
are **kept for 3 years** as a legal record, with the account's email address
(pending the legal adviser's confirmation); other messages and reports are
deleted with the account. Received documents history is kept for 12 months.

**Rollback:** switches off → routes return 404 and the sections disappear;
data is kept.

## Slice 3: customer-to-partner sharing with one firm key (approved 2026-12-10)
**Why now:** partners want customers to share documents with them, and the
partner team is building its own app. The partner server, team keys and
staff keys (decisions 2, 3 and 5) are not ready, so this slice uses **one
encryption key per firm**, held in the firm's own system. It changes
decision 8 to work with that key and brings it forward from phase 2.

**Risk: HIGH.** Customer documents leave Tijori, encrypted to an outside
firm. Needs an independent cryptography review before production; staging
is allowed before the review. Legal and privacy updates before production.

**Decisions:**
1. **Firm encryption key.** The firm creates one X25519 key pair in its own
   system. Only the **public** key is sent to Tijori
   (`PUT /api/v1/partner/key`). Tijori never receives or stores the private
   key.
2. **Making sure the key is real.** At onboarding the Tijori team confirms
   the firm's **whole public key** with the firm by phone or in person
   (`confirm-partner-key`, audited); sharing stays off until then. The
   customer's app **pins** the key at the first share and refuses to share
   if it changes. If the firm's key changes, sharing **stops** until the
   Tijori team confirms the new key and the customer accepts it. A
   fingerprint the customer can check themselves is **not in this slice**
   (decided 2026-12-10); a 6-digit one would be too short to be safe.
3. **The customer shares** (from Partners → the firm → Share documents, or
   from a record → Share with a partner): only connected firms, only the
   firm's categories; **files and/or fields**; a **purpose**; an access
   period of **7, 30 or 90 days (default 30)**. Review screen with notice
   `partner-share-1.0` and the warning "ABC & Co. can download copies.
   Revoking stops access in Tijori but can't delete copies already
   downloaded."
4. **Encryption on the phone.** The phone decrypts each chosen item and
   **encrypts a fresh copy for the share**: a new key per value, sealed to
   the pinned firm key with the customer's account key as sender (envelope
   v2), bound to the share and the item (`shr:<share>|fld:<field key>`,
   `shr:<share>|file:<file>|name` / `content`). The share is a **snapshot**:
   later edits to the record don't change it, and the firm never holds a
   key to the customer's vault copy. Tijori stores only the new ciphertext.
   (Decided 2026-12-10 instead of re-wrapping the vault keys.)
5. **The firm fetches** with its API key: `GET /partner/shares` (ids,
   category, counts, dates), `GET /partner/shares/{id}` (fields and file
   list), `GET /partner/shares/{id}/files/{file}`. **Tijori logs every
   fetch itself** in the customer's **access log**; the firm doesn't have to
   report downloads (decided 2026-12-10).
6. **Revoke and expiry.** The customer can revoke at any time; shares end
   when their access period ends. Then the API answers 410 and the wrapped
   keys are **deleted**.
7. **Telling the firm.** The firm checks `GET /partner/shares` and
   `GET /partner/requests` itself. Signed webhooks come later.
8. **Consent and legal.** New consent purpose `partner_share`, recorded in
   the same transaction as the share. Privacy Policy update (the firm is an
   independent data fiduciary for what it receives). Partner Agreement
   clauses on protecting the firm key, controlling staff access, keeping
   and deleting data.
9. **Not in this slice:** team and staff keys, the partner server and
   signed staff actions, webhooks. Tijori can't control which staff member
   opens a share; the firm is accountable under the Partner Agreement.
10. **The firm requests documents** (decision 8, adapted):
    1. `POST /api/v1/partner/requests`, accepted connection required:
       items (each with a suggested category and sub-type code), purpose
       (`itr_filing`, `investment_review`, `insurance_servicing`, `kyc`,
       `loan_application`, `legal_matter`, `other`), due date (at most 90
       days ahead), optionally the family member it's for. Item names,
       reason and notes are **sealed to the customer's key**; Tijori sees
       only the purpose code, item count, categories and dates.
    2. Limits: 20 items per request; 5 open requests per firm per customer.
       Blocked or paused → 404.
    3. The customer answers in Partners → the firm → Requests, per item:
       pick an existing record (choosing fields and files), **upload new**
       (saved to the vault in the suggested category first, then shared),
       or decline. Optional note sealed to the **firm key**.
    4. Same review screen and notice; approval creates a share **linked to
       the request**.
    5. `GET /api/v1/partner/requests/{id}`: `open`, `partly_answered`,
       `answered`, `declined`, `expired`. Unanswered requests expire 30 days
       after the due date.
    6. The customer can decline the whole request, block or report the
       firm.

**Threats (slice 3):**

| Threat | Mitigation | Residual risk |
|---|---|---|
| Tijori's server swaps the firm key | Hand confirmation of the whole key at onboarding; the customer's app pins the key; a key change stops sharing | **The customer can't check the key themselves** (no fingerprint in this slice); a swap before the first share relies on Tijori's confirmation |
| The firm's key is wrong but not malicious (typo, wrong environment) | Hand confirmation; staging and live keys separate | None known |
| The firm's private key leaks | Short access periods, revoke, wrapped keys deleted at expiry; the firm reports it and registers a new key | **Everything currently shared with that firm is exposed** |
| The firm's API key alone is stolen | It fetches only ciphertext; rate limits; alerts on unusual downloads | Metadata (counts, dates, categories) |
| Misuse by staff in the firm's app | Partner Agreement; access log shown to the customer; firm accountable as data fiduciary | **No per-staff control by Tijori** |
| Downloaded copies kept after revoke | Warning before approval; Partner Agreement | Can't be undone |
| A wrapped key replayed onto another share | Context bound to share and item | None known |
| The customer shares the wrong thing | Review screen; revoke | Copies already downloaded |
| A firm floods a customer with requests or uses misleading item names | Connection required; limits; block and report; verified firm name on every request | Hasty sharing; limited by review screen and expiry |
| A firm asks outside its categories | Checked against the firm's categories (403) | None known |
| Tijori sees metadata | Category, counts, sizes, dates only; names and content encrypted | As today |

**Partner side:** create and protect the firm key (recommended on their
server or a key service, not staff phones); register it and confirm the
fingerprint; fetch, decrypt and confirm downloads. The partner guide gets a
section with test values.

**Build order:** (1) server: firm key and confirmation, shares, requests,
partner API, revoke, expiry, access log, consent and notice versions;
(2) customer app: Share flow, Requests, review screen, fingerprint pin,
shared list with revoke; (3) partner guide, Privacy Policy draft (shown
first); (4) staging, then the independent cryptography review before
production.

**Switches:** the existing `TIJORI_PARTNER_API` and `TIJORI_PARTNERS`; off
in production.

**Rollback:** switches off → routes return 404 and the sections disappear;
shares stop being served; data is kept.

## Slice 4: firms behind a partner portal (approved 2026-12-16)
**Why now:** one partner portal uses one Tijori API key for many firms. On
every call it sends the acting firm in `X-Tijori-Firm-Id`,
`X-Tijori-Firm-Name` and `X-Tijori-Firm-Type`. Tijori ignores these today,
so a customer who accepts one firm counts as accepting them all, and the
last key registered replaces the others.

**Risk: HIGH.** Changes who Tijori trusts and how shares are encrypted (one
share sealed to several staff keys). Needs an independent cryptography
review and a legal review of the Portal Agreement before production.

**Decisions:**
1. **Portal partners.** The Tijori team runs
   `set-partner-portal <partner-id> --key-url <https address>` **once per
   portal**, after confirming the address with the partner team by phone.
   It marks the partner as a portal and saves the address keys are fetched
   from (audited). The address must be HTTPS and a public domain name (no IP
   address, private or local address) and is checked with one test call.
   Only this command can set or change it; a change emails the Tijori team
   and fetches all keys again. The portal signs a **Portal Agreement**: it
   checks every firm and its staff and switches off firms that leave. Firm
   headers from a non-portal partner → 400; a portal call without a
   Firm-Id → 400.
2. **A firm is the portal plus the Firm-Id.** Each firm is its own row in
   `partners`, with `parent_id` = the portal and `external_id` = the
   Firm-Id (plus name, kind, status, renamed date). A firm row has **no
   usable API key of its own**: only the portal's key with the firm headers
   acts for it. Direct partners are unchanged. Headers: Firm-Id 1–40 letters, digits or `-`; name
   percent-decoded, 2–100 characters, no control characters, may not
   contain "Tijori"; type from the firm kinds in decision 4.
3. **Firms appear by themselves** on first use; at most 50 new firms per
   portal per day; a daily email to the Tijori team lists new firms and new
   staff keys. The invitation reads "**Rao & Co** (Chartered Accountant)
   wants to connect · through *[portal]* · Details checked by *[portal]*,
   not by Tijori". A name change shows connected customers the old and new
   names; they acknowledge it at their next share.
4. **Everything belongs to a firm:** connections, blocks, pauses,
   deliveries, requests, shares, access log and reports already belong to a
   partner row, so they belong to the firm's row (one connection per firm
   and customer). Every rule applies per firm (15-minute check, 7 days after a decline,
   404 when blocked or paused, 5 open requests). Every partner call checks
   that the object belongs to the firm asking; otherwise 404.
5. **Staff keys, fetched by Tijori.** Each staff member's key pair is made
   on their own device (Android or web); the private key never leaves it.
   The portal tells Tijori "keys changed for firm X" (no key in the
   message); Tijori fetches `<key-url>/{firm_id}/keys` itself: valid
   certificate, no redirects, timeout and size limit, at most 20 keys per
   firm and 3 new keys per firm per day. Tijori re-checks daily and keeps
   the last good keys if the portal is down. Keys uploaded through the API
   are ignored for portal firms.
   - **Sharing:** the phone locks each item once with a fresh item key and
     seals that key only to the staff **assigned to this customer** by the
     firm (one or more, at most 5). The portal names them with
     `PUT /partner/firms/self/customers/{tijori_id}/staff` (key IDs only,
     each one of the firm's fetched keys; audited). The review screen shows
     how many staff it goes to and their key IDs.
   - A change of assigned staff, or a changed or removed key, warns the
     customer and stops sharing with that firm until accepted. New staff
     open new shares only; removed staff get nothing new.
   - **No staff assigned yet (approved 2026-12-18).** A portal may mark at
     most one key per firm as the firm head (`"role": "head"` in its keys
     list). When a customer shares with a firm that has assigned no staff
     to them (or all assigned staff left), the share is sealed to the
     head's key only. The app names the recipient ("the firm head, key …")
     and the customer confirms before the first share; the phone remembers
     the head key like a staff set, and any change to it, or a later staff
     assignment, needs a new confirmation. Earlier shares are not re-sent
     or re-sealed. Moving the head mark is not a new key (no daily limit
     used). With no assigned staff and no head, the firm can't receive
     shares.
   - **Later:** the portal signs staff keys, and Tijori and the phones
     check the signatures; an optional code the customer can compare with
     the staff member.
6. **Categories:** the firm type's list (decision 4) within the portal's
   own allowed categories; anything else → 403.
7. **Rate limits:** 60 a minute per firm, 600 a minute per portal.
8. **Switching off a firm:** by the portal
   (`POST /partner/firms/self/disable`) or the Tijori team
   (`revoke-partner --firm`). Access stops at once, the firm's sealed copies
   are deleted, its customers are told, and the Firm-Id can't be reused.
9. **Not in this slice:** signing keys; callbacks to the portal.

**Existing data:** direct partners need no change. Everything the portal did before this slice belonged to its
**one firm**; during the upgrade,
`assign-portal-data <portal-id> --firm-id … --firm-name … --firm-type …`
moves it to that firm. Customers keep their connections and shares; the
firm's keys are fetched again.

**Until this is live:** only one firm uses the portal on production, and
the Tijori team confirms no key the portal registers.

**Switch:** `TIJORI_PARTNER_FIRMS`, off in production; while off, portal
calls → 400.

**Rollback:** switch off; data is kept; firms are not merged back.

**Threats (slice 4):**

| Threat | Mitigation | Residual risk |
|---|---|---|
| Portal API key stolen | Keys fetched from the portal's address, never accepted from the API; per-firm consent; limits; daily email | Invitations under any firm name; the customer must still accept |
| Portal API key stolen, customer reassigned | Only the firm's fetched staff keys can be assigned; reassignment warns the customer and needs acceptance; audited | A real staff member of the same firm the customer didn't expect, if the customer accepts without reading |
| Portal server broken into | Daily email; 3 new keys per firm per day; key-change warning; Portal Agreement | **Can serve a fake staff key; new shares with that firm reach it.** Closed by signing keys later |
| Portal marks the wrong key as head | Keys only from the registered key address; new-key daily limit; customer sees and confirms the head key; a head change asks again; audit event `partner.share_to_head` | That key receives documents from customers with no assigned staff, if they accept without reading |
| Tijori server broken into | Phone remembers keys and warns on change | Could swap a key before a customer's first share. Closed by signing keys later |
| Portal web code changed (web holds staff keys) | Portal Agreement: strict CSP, no third-party scripts, protected build, non-exportable keys | Could read a key while the page is open |
| Staff device lost or replaced | New key; customers warned and share again | Shares sealed only to the old key can't be opened |
| Staff member leaves | Key removed; nothing new reaches them | Keeps what was already downloaded |
| Tijori made to call other addresses | Address set only by command; HTTPS, public domain, no redirects | — |
| Look-alike firm name | "Checked by [portal], not by Tijori"; "Tijori" refused; Report; switch off | Customers who don't read it |
| Cross-firm access (bug) | Firm check on every call; default 404; tests with two firms and two portals | — |
| Old portal data given to the wrong firm | Only one firm used it, confirmed before `assign-portal-data` | — |

## Independent approvals and date
Accepted in principle by the product owner on 2026-12-02 (status stays
Proposed until the reviews below).

Slice 3 (customer-to-partner sharing with one firm key) approved by the
product owner on 2026-12-10, with access periods 7/30/90 days (default 30),
files and fields, and partner requests in the slice. Step 1 (server)
approved the same day with: a fresh encrypted copy per share instead of
re-wrapping vault keys; automatic fetch logging; no customer-checkable
fingerprint yet; notice `partner-share-1.0` as drafted. Step 3 approved
the same day: the partner guide section "Sharing and requests" (with
published test values) and Privacy Policy 1.3 ("Sharing with a firm"),
current only while `TIJORI_PARTNER_API` is on.

Slice 4 (firms behind a partner portal) approved by the product owner on
2026-12-16, with: each staff member's own key, made and kept on their
device (Android and web); keys fetched by Tijori from an address set once
per portal, instead of hand confirmation or automatic trust; portal signing
keys later; the 20-digit code optional; the portal's earlier data moved to
its one firm; and the rule above until it is live. Changed by the product
owner on 2026-12-17: shares go only to the staff assigned to the customer
(one or more, named by the portal with key IDs); no staff names; the code
later. Changed by the product owner on 2026-12-18: while no staff
is assigned to a customer, shares go to the firm head's key alone, after
the customer confirms it.

Pending:
- independent cryptography review of slice 4 (sealing to several staff
  keys, fetched keys, staff assigned per customer, the firm head) before `TIJORI_PARTNER_FIRMS` is
  on in production;
- legal review of the Portal Agreement (firm and staff checks, DPDP roles
  of the portal and the firms);
- independent cryptography review of slice 3 (firm key confirmation and
  pinning, sealing a fresh copy to the firm key, share and request contexts) before
  it is switched on in production;
- independent security and cryptography review (firm, team and staff keys;
  signed staff actions; re-wrapping; the server-to-server link; the shared
  envelope package);
- separate security review of the partner server and partner app before
  go-live;
- legal review (Partner Agreement, DPDP roles, grievance period,
  "downloaded copies" wording, rights-request routing, partner app privacy
  policy).

Defaults to confirm before build: categories per firm kind; partners may
download shared documents (warned and logged); access periods 7/30/90 days
and 30-day expiry; addresses partners.tijori.in / partner-api.tijori.in and
package `ai.tijori.partner`; firms verified by hand by the Tijori team.
