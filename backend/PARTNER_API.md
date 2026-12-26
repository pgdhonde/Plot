# Tijori Partner API — sending documents to a customer's Tijori

For CAs, advisors, builders, banks and insurers who want to deliver
documents (an ITR acknowledgement, a sale deed at flat handover…) straight
into a customer's Tijori instead of by email. ADR-017 slice 1.

Last updated 10 December 2026.

## How it works

1. **The customer gives you their Tijori ID.** Every customer has one, like
   `TJ-7K4P9-2QXMA` (Partners in the app). It doesn't change. The customer
   can **pause partner requests** at any time; while paused, their ID
   answers exactly like an unknown one (404).
2. **You ask to connect.** The customer sees your name, kind and the
   categories you may send to, and accepts, declines or blocks you. **You
   can fetch their key and deliver only after they accept.**
3. **You fetch their public key** for that ID.
4. **You encrypt each field, and each file's name and content, on your
   side** to that key. Tijori's servers only ever receive ciphertext — not
   even Tijori can read what you send.
5. **The customer reviews it** under Partners → Received documents and
   approves it (into a category you may send to) or rejects it. Nothing is
   saved to their vault until they approve. **Undecided deliveries are
   deleted after 30 days**; the customer is reminded 5 days before.

## Servers

| | Address |
|---|---|
| Staging (for testing) | `https://staging.tijori.in` |
| Production | Given to you when your firm is approved for live use |

Staging is a separate system with test accounts only. Staging and
production use different API keys, and a key for one doesn't work on the
other. Never send real customer documents to staging.

## Getting access

Partners are onboarded manually after verification. Tijori issues an API key
(`tpk_…`) for each server. It is shown once, and it is limited to the
categories you may send to (for example, a CA: `tax`, `investments`; a
builder: `property`, `legal`). Keep it in a secret manager, never in an app
or a web page. Tell us straight away if it may have leaked, and we will
revoke it and issue a new one.

## Connections

Tijori doesn't notify you when a customer answers. To check, send
`POST /api/v1/partner/connections` again with the same Tijori ID. While a
request is `pending` or `active`, this only returns the status. **After a
decline or disconnect, a repeat more than 7 days later sends the customer a
new request**, so stop checking once you see `declined` or `disconnected`,
and ask again only if the customer wants you to. Please check no more often
than every 15 minutes.

| Status | Meaning |
|---|---|
| `pending` | Waiting for the customer |
| `active` | Accepted: you can fetch the key and send |
| `declined` / `disconnected` | You can ask again after 7 days |

A customer who has **blocked** you, or who has **paused** partner requests,
looks exactly like an unknown Tijori ID (404). You can fetch keys and send
only to customers who **accepted** your request (otherwise 403).

## Endpoints

All requests: HTTPS, header `X-Tijori-Partner-Key: tpk_…`.
Limit: 60 requests/minute per partner.

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/v1/partner/categories` | The category and sub-type codes you may send (see below) |
| POST | `/api/v1/partner/connections` | Ask to connect: `{"tijori_id": "…"}` → `{"status": "pending" \| "active" \| "declined" \| "disconnected"}` |
| GET | `/api/v1/partner/recipients/{tijori_id}/key` | Customer's X25519 public key (base64) |
| POST | `/api/v1/partner/deliveries` | Deliver sealed fields; announce files. Requires `Idempotency-Key` |
| POST | `/api/v1/partner/deliveries/{id}/files` | Add one sealed file (one request per file) |
| GET | `/api/v1/partner/deliveries/{id}` | Status: `uploading`, `pending`, `accepted`, `rejected`, `withdrawn`, `expired` |

```json
GET /api/v1/partner/recipients/TJ-7K4P9-2QXMA/key
→ {"tijori_id": "TJ-7K4P9-2QXMA", "public_key": "<base64, 32 bytes>", "key_version": 2}
```

```json
POST /api/v1/partner/deliveries   (and GET /api/v1/partner/deliveries/{id})
→ {"id": "0f1e…e1f0", "status": "uploading", "files_expected": 2, "files_received": 0}
```

Fetch the key just before each delivery; don't keep it. If the customer sets
up their account again, their key changes.

```json
POST /api/v1/partner/deliveries
Idempotency-Key: 0f1e2d3c4b5a69788796a5b4c3d2e1f0

{
  "id": "0f1e2d3c4b5a69788796a5b4c3d2e1f0",
  "tijori_id": "TJ-7K4P9-2QXMA",
  "category_code": "0019",
  "subtype_code": "0019-00001",
  "title_meta": "ITR FY 2025-26",
  "fields": [
    {"field_key": "Acknowledgement no.", "ciphertext": "…", "nonce": "…",
     "wrapped_dek": "…", "key_version": 2}
  ],
  "files_expected": 2,
  "sent_by": "Priya S., Tax team",
  "for_person": {"ciphertext": "…", "nonce": "…", "wrapped_dek": "…",
                 "key_version": 2}
}
```

```json
POST /api/v1/partner/deliveries/0f1e2d3c4b5a69788796a5b4c3d2e1f0/files

{
  "id": "a1b2c3d4e5f60718293a4b5c6d7e8f90",
  "kind": "document",
  "mime_type": "application/pdf",
  "size_bytes": 182344,
  "name":    {"ciphertext": "…", "nonce": "…", "wrapped_dek": "…"},
  "content": {"ciphertext": "…", "nonce": "…", "wrapped_dek": "…"}
}
```

- `id`s are 32 lower-case hex characters **you** choose (needed up front:
  the encryption binds each value to its delivery and file).
- A delivery with `files_expected > 0` stays `uploading` — invisible to the
  customer — until every file has arrived. Retrying a file with the same
  `id` is safe.
- `category_code` and `subtype_code` are required (see *Category codes*).
- `title_meta`, `field_key`, file sizes and MIME types are
  visible before decryption — **never put names, numbers or other personal
  data in them**. File names are encrypted.
- Retrying a delivery with the same `Idempotency-Key` returns the original.
- Optional (slice 2): `sent_by` is the staff member who sent it (up to 100
  characters). **Tijori can read it** and shows it as "name given by the
  firm": a staff name only, never customer data. `for_person` says who the
  document is for (for example a family member's name). It is **sealed** to
  the customer exactly like a field with the key `__for_person` (context
  `dlv:<delivery id>|fld:__for_person`, envelope v2, so `id` is required);
  Tijori can't read it. The customer's app uses it to suggest where to save.

Limits: 40 fields, 64 KB per field, 256 KB per delivery request; 10 files,
10 MB each sent whole (up to 200 MB each in chunks, see *Large deliveries*);
images (JPEG, PNG, WebP, HEIC), PDF and voice notes (audio/mp4). Whole files
also count towards the inbox and daily limits described there.

## Category codes

Every delivery names a **category code** (4 digits) and a **sub-type code**
(category code, a hyphen, 5 digits), for example `0001` Bank account and
`0001-00005` Fixed Deposit (FD). `GET /api/v1/partner/categories` lists the
codes your key may use, with the names the customer sees:

```json
[{"code": "0019", "name": "Income tax",
  "subtypes": [{"code": "0019-00001", "name": "Income Tax Return (ITR)"},
               {"code": "0019-00002", "name": "Form 16 / 16A"}]}]
```

- **Codes never change meaning and are never reused**, so you can store
  them. Names may be reworded; the code stays the same.
- New sub-types get new codes at the end of their category.
- A code that is withdrawn is refused (422) and never given to anything
  else.
- Errors (422): `unknown category code`, `unknown sub-type code`,
  `sub-type code does not belong to this category`,
  `this category is not open to partners yet`. A category your key may not
  use: 403.

## Encryption (required): envelope v2

Must match exactly; `tools/partner_send.py` is the reference, tested against
the app's own code in CI (`tests/test_partner_envelope_v2.py`,
`mobile/test/partner_envelope_test.dart`).

```
per value (a field, a file name, a file content):
  dek         = 32 random bytes
  content     = AES-256-GCM(dek, nonce[12], data, aad="tijori-v2|data|<context>")  → ct ‖ tag
  eph         = fresh X25519 key pair
  kek         = HKDF-SHA256(X25519(eph, recipient), salt="tijori",
                            info="tijori-dek-wrap-v2", len=32)
  wrapped_dek = 0x02 ‖ eph_public[32] ‖ wnonce[12] ‖
                AES-256-GCM(kek, wnonce, dek,
                  aad="tijori-v2|wrap|<context>|from:<eph b64>|to:<recipient b64>")

contexts (each part URI-encoded, e.g. a space is %20):
  field         dlv:<delivery id>|fld:<field key>
  file name     dlv:<delivery id>|file:<file id>|name
  file content  dlv:<delivery id>|file:<file id>|content
```

Use a fresh DEK, ephemeral key and nonces for every value. Base64
everything (standard, padded). Fields carry `key_version: 2`. The older v1
envelope (no context, `info="tijori-dek-wrap-v1"`) is still accepted for
fields only, and will be retired.

### Test values

Encrypt with these fixed inputs. Your output must match exactly. (Fixed
inputs are for testing only; always use random values in real use.)

```
recipient private key (hex)  6465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f80818283
recipient public key         fZwkMWU5glwYluV/KBl3Rnk85gy+461H2p0HuF+lXio=
delivery id                  0123456789abcdef0123456789abcdef
field key / value            "Acknowledgement no." / "123456789012345"
context                      dlv:0123456789abcdef0123456789abcdef|fld:Acknowledgement%20no.
ephemeral private key        07 × 32 bytes
dek                          08 × 32 bytes
nonce                        09 × 12 bytes
wrap nonce                   0a × 12 bytes

→ nonce        CQkJCQkJCQkJCQkJ
→ ciphertext   Y8/2Qy41+ZK/pI7cSsgBiQTfktmJ+cwBd/dDcqcALQ==
→ wrapped_dek  AhO+T+rq8gTH/TNY/JwAchiB0XQngSgifsZ0839/6XttCgoKCgoKCgoKCgoKTcPB9vg/avy8dOvZNkuPW7UFgaUNgt6x6d0gmXO34TCOfUeT3btMCi3aGQHJRR6m
```

We can also give you our Python reference client (`partner_send.py`), which
produces these values.

## Sharing and requests: receiving documents from customers

A customer can share records and files from their Tijori with your firm,
on their own or in answer to a request you send. Everything is encrypted on
the customer's phone to **your firm key**. Tijori's servers cannot read it.

### 1. Your firm key

- **Make the key:** generate one X25519 key pair in your own system. Keep
  the private key there. Never send it to Tijori, and never put it in a
  staff phone or browser.
- **Register it:** `PUT /partner/key` with
  `{"public_key": "<base64, 32 bytes>"}`. The status starts as `unconfirmed`.
- **Get it confirmed:** send the same base64 key to the Tijori team through
  your agreed channel, not by email alone. We check it character by
  character on a call and then mark it `confirmed`. Customers can share
  with you only after that. On the **staging** server only, keys are
  confirmed automatically when you register them, so you can test without
  this step (they stay confirmed if staging later turns this off).
  Production always needs the check.
- **Check the status:** `GET /partner/key` returns `public_key`,
  `key_version` and `status` (`none`, `unconfirmed` or `confirmed`).
- **Change the key:** registering a new key raises `key_version` and puts
  the status back to `unconfirmed`. Customers who shared with you before see
  a warning and have to accept the new key. Shares that already exist stay
  sealed to the old key, so keep the old private key until those shares end.

### 2. Asking a customer for documents

`POST /partner/requests`

```json
{
  "id": "<32 hex>",
  "tijori_id": "TJ-XXXX-XXXX",
  "purpose": "itr_filing",
  "due_date": "2027-01-31",
  "items": [
    {"id": "1", "category_code": "0019", "subtype_code": "0019-00001",
     "name": {"ciphertext": "...", "nonce": "...", "wrapped_dek": "..."}}
  ],
  "reason": {"ciphertext": "...", "nonce": "...", "wrapped_dek": "..."},
  "for_person": {"ciphertext": "...", "nonce": "...", "wrapped_dek": "..."}
}
```

- **Connection:** you must already have an accepted connection with this
  customer.
- **Purposes:** `itr_filing`, `investment_review`, `insurance_servicing`,
  `kyc`, `loan_application`, `legal_matter`, `other`.
- **Limits:** up to 20 items per request (item ids: up to 16 lowercase
  letters or digits, different within the request), and up to 5 open
  requests per customer. The due date can be at most 90 days ahead.
- **Sealing:** item names, the reason and the person the request is for are
  sealed **to the customer**, using a new throwaway key pair for each value
  (envelope v2, exactly as for deliveries). Get the customer's public key
  the same way as for deliveries. `reason` and `for_person` are optional.
- **Category and sub-type codes** are not sealed. Tijori uses them to show
  the customer what kind of document you're asking for.
- **Expiry:** a request expires 30 days after its due date.
- **Reading requests:** `GET /partner/requests` and
  `GET /partner/requests/{id}` show each item's status: `open`, `shared` or
  `declined`.

```
contexts (sealed to the customer):
  item name    req:<request id>|item:<item id>|name
  reason       req:<request id>|reason
  for person   req:<request id>|for_person
```

### 3. Reading shares

- **List:** `GET /partner/shares` returns summaries: `id`, `tijori_id`,
  `request_id`, `category_code`, `purpose`, `field_count`, `file_count`,
  `status`, `created_at` and `expires_at`.
- **Open:** `GET /partner/shares/{id}` returns the sealed fields, the file
  list (with sealed names), an optional sealed note, `customer_public_key`
  and `firm_key_version`.
- **Download a file:** `GET /partner/shares/{id}/files/{file id}` returns
  the sealed content.

A share appears only once all its files have arrived. Each value is
envelope v2, sealed **from the customer's account key to your firm key**:
the 32 bytes after the `0x02` in `wrapped_dek` are the customer's public
key, not a throwaway key. Before decrypting, check that they match
`customer_public_key`. Use the private key for `firm_key_version`.

```
contexts (sealed to your firm key):
  field         shr:<share id>|fld:<field key>
  file name     shr:<share id>|file:<file id>|name
  file content  shr:<share id>|file:<file id>|content
  note          shr:<share id>|note
```

- **Access periods:** the customer picks 7, 30 or 90 days (30 is the
  default). When the period ends, or the customer stops sharing or
  disconnects, the share ends and Tijori deletes the sealed copy. Download
  what you need to keep while the share is active. Your obligations for what
  you keep are set by your agreement with the customer and by the law.
- **Logging:** Tijori logs every open (`opened`) and every file download
  (`file_downloaded`). The customer can see this log in the app.

### Test values

Fixed inputs, for testing only. The app's own code opens these values in CI
(`mobile/test/partner_envelope_test.dart`).

```
firm private key (hex)       6465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f80818283
firm public key              fZwkMWU5glwYluV/KBl3Rnk85gy+461H2p0HuF+lXio=
customer private key         11 × 32 bytes
customer public key          e06Qm75//kTEZaIgA31gjuNYl9Me+XLwf3SJLLD3PxM=
dek / nonce / wrap nonce     08 × 32 / 09 × 12 / 0a × 12

A shared field — decrypt with the firm private key:
share id       fedcba9876543210fedcba9876543210
context        shr:fedcba9876543210fedcba9876543210|fld:PAN%20number
nonce          CQkJCQkJCQkJCQkJ
ciphertext     E7+GM14y/Jmy0tRBrhNbposDBzOMKg3FO6k=
wrapped_dek    AntOkJu+f/5ExGWiIAN9YI7jWJfTHvly8H90iSyw9z8TCgoKCgoKCgoKCgoK1JCfHEHyb7g5dfNhlJ8IuvNS/m6uQ1aw4ABIzRvmNYuW9zbNsgOts5sHtSqvD/1R
→ "ABCDE1234F"

A request item name — encrypt to the customer public key, ephemeral private key 07 × 32 bytes:
request id     00112233445566778899aabbccddeeff
item id / name "1" / "Form 16 for FY 2025-26"
context        req:00112233445566778899aabbccddeeff|item:1|name
→ nonce        CQkJCQkJCQkJCQkJ
→ ciphertext   FJK3Gjsy+Irg+83OP6UUR5goME41F203739Tk83n8oRU0kriHno=
→ wrapped_dek  AhO+T+rq8gTH/TNY/JwAchiB0XQngSgifsZ0839/6XttCgoKCgoKCgoKCgoKU+WlczrVIpFylC6+4pQrZcRtSZIPSzq9E3LzxhtGmcUsA13aAQuexVGoBQ+UpTj1
```

### Errors for sharing and requests

| Code | Meaning |
|---|---|
| 403 | `the customer has not accepted a connection`, or the category isn't allowed for your key |
| 404 | Unknown share or request, or one that isn't yours (a share still uploading is also 404) |
| 409 | `too many open requests for this customer`, or a duplicate request id |
| 410 | The share ended (`share expired` or `share revoked`); its contents are deleted |
| 422 | `public_key must be 32 bytes (X25519)`, `too many items`, `item ids must be different`, `due_date must be within the next 90 days`, unknown codes |

### 4. Large files (stream-v1)

Files of 10 MB or less are shared exactly as described above ("whole-v1").
Nothing changes for them, and your current code keeps working.

A customer can also share files **up to 200 MB** (and up to 1,000 MB in
total per share) with a firm whose software reads **stream-v1**. Such a
file is encrypted on the customer's phone in pieces of 1 MiB ("chunks"). You
download and open it one chunk at a time.

#### Turning it on

`PUT /partner/capabilities`

```json
{"file_formats": ["whole-v1", "stream-v1"]}
```

- `GET /partner/capabilities` shows your current list. The default is
  `["whole-v1"]`.
- `whole-v1` must stay on the list.
- Until you add `stream-v1`, customers can't share files over 10 MB with
  you. Their app tells them why.
- Turn it on only once your software passes the test values below.

#### Reading a share with large files

In `GET /partner/shares/{id}`, each file has `content_format`. For
`"stream-v1"` it also has:

```json
{
  "id": "<file id>",
  "content_format": "stream-v1",
  "size_bytes": 52428800,
  "chunk_size": 1048576,
  "chunk_count": 50,
  "stream_header": "<base64, 45 bytes>",
  "content_key": {"wrapped_dek": "<base64>"},
  "name": {"ciphertext": "...", "nonce": "...", "wrapped_dek": "..."}
}
```

- `GET /partner/shares/{id}/files/{file id}` returns the same fields, with
  `"content": null`.
- Download each chunk with
  `GET /partner/shares/{id}/files/{file id}/chunks/{n}`, for `n` from `0` to
  `chunk_count − 1`.
  - The answer is raw bytes (`application/octet-stream`), not JSON.
  - Each chunk is 1 MiB + 16 bytes, except the last, which is shorter.
- Downloading chunk `0` is logged as `file_downloaded`, and the customer
  sees it.

#### Opening a large file

1. **Unwrap the file key (DEK)** from `content_key.wrapped_dek`. This is
   exactly the same as a whole file today: envelope v2, from the customer's
   account key to your firm key, with context
   `shr:<share id>|file:<file id>|content`. Check the sender key against
   `customer_public_key` as usual.
2. **Read the header** (`stream_header`, 45 bytes):

   ```
   "TJS1" | 0x01 (version) | 0x14 (chunk size 2^20) | salt (32 bytes) | prefix (7 bytes)
   ```

   Refuse anything else.
3. **Derive the file key:**

   ```
   file key = HKDF-SHA256(key = DEK, salt = salt,
                          info = "tijori-stream-v1|" + context, length = 32)
   ```

4. **Open chunk n** with AES-256-GCM:

   ```
   nonce = prefix (7) | n as 4 bytes big-endian | 0x01 if last chunk else 0x00
   aad   = the 45-byte header
   ```

   The last 16 bytes of each chunk are the GCM tag.

**Rule (also in your partner agreement):** do not use, show, scan or save
any part of the file until **every** chunk has opened, in order, **and the
last one opened as the last** (flag `0x01`). If any chunk fails, throw away
everything from this file and download it again. A file that stops early
or has chunks swapped will fail. It never opens as a shorter or different
file.

Our Python reference for steps 2–4 is `tools/stream_v1.py`.
`python tools/partner_send.py fetch-share <server> <share id> <key file> --out <folder>`
downloads a share and opens everything in it with your firm private key,
large files included. It is working sample code, not something to run in
production as is.

#### Firms behind a portal

`content_key` holds `wraps` instead of `wrapped_dek`: one entry per assigned
staff key, as for other values. Each staff member unwraps their own entry.
Everything else is the same.

#### Limits and retries

- Chunk downloads have their own allowance: **600 per minute** per firm.
  Other calls stay at 60 per minute.
- On `429`, wait as `Retry-After` says, then carry on from the chunk that
  failed. You don't need to start the file again.
- On a dropped connection, fetch the same chunk again. Chunks don't change.

```
contexts (sealed to your firm key):
  file content (whole or large)   shr:<share id>|file:<file id>|content
```

#### Test values for large files

The same keys as the sharing test values above. Plain byte `i` of the file
is `(i * 7 + 3) & 0xFF`. All values are in
`tests/fixtures/stream_v1_share_vectors.json`. Run
`python tools/partner_send.py test-chunks <folder>` to write the sealed
chunks as files (`case<size>/<n>.bin`) to test your own code against. The
app and the server check the same file in CI.

```
share id       fedcba9876543210fedcba9876543210
file id        0123456789abcdef0123456789abcdef
context        shr:fedcba9876543210fedcba9876543210|file:0123456789abcdef0123456789abcdef|content
content_key    {"wrapped_dek": "AntOkJu+f/5ExGWiIAN9YI7jWJfTHvly8H90iSyw9z8TCgoKCgoKCgoKCgoK1JCfHEHyb7g5dfNhlJ8IuvNS/m6uQ1aw4ABIzRvmNYuN6PfXEp13WieA7FtxsmFj"}
→ dek          08 × 32 bytes
stream_header  VEpTMQEUDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwNDQ0NDQ0N
               (salt 0c × 32 bytes, prefix 0d × 7 bytes)

A 13-byte file (one chunk, the last):
chunk 0        fQh6B8euchCB14zI4DAYjbfC3RMN1J2gwy33q84=
→ plain        SHA-256 da92597518961b4c9909e090fcb1e11200e76b57a936ad0c54b2c431f9058ec3

A 2,097,252-byte file (3 chunks: 1048592, 1048592, 116 bytes):
chunk SHA-256  1051e94feaf6c1b2469ef3bfc166846102829148dece7adb771b561882b06cd4
               6a46a7328e3d25868d52f315def3567eb305b95b556547ec678d164208a575df
               ee5a2f99946d0e25e05def639cc976deff0732ef8e3325293e1573910285b1d7
→ plain        SHA-256 86444a76243f4b755f7c834e2d4b4f22857ab0ae9bc931c18203b45279973d5e

Must fail (show nothing): chunks 0 and 1 swapped; the last chunk left out;
the context with another file id; the last chunk opened without the last flag.
```

#### Errors for large files

| Code | Meaning |
|---|---|
| 404 | Unknown share, file or chunk number, or not a stream-v1 file |
| 410 | The share ended; its chunks are deleted |
| 422 | `whole-v1 must stay on the list`, or an unknown format |
| 429 | Too many chunk calls; honour `Retry-After` |

## Large deliveries (stream-v1): sending big files to a customer

Files of 10 MB or less are delivered exactly as described above
("whole-v1"). Nothing changes for them, and your current code keeps working.

You can also deliver files **up to 200 MB** into a customer's Tijori, in
pieces of 1 MiB ("chunks"), once your software sends **stream-v1**. The
format is the same one customers use to share large files with you
(*4. Large files*), with your delivery's context.

**Availability:** this is switched on per server. On a server where it is
still off, the upload endpoints below answer `404`. Build and test against
staging first.

#### Turning it on

Declare stream-v1 with `PUT /partner/capabilities`
(`{"file_formats": ["whole-v1", "stream-v1"]}`), the same switch as for
reading large shares. Until you do, starting a chunked upload answers `409`.

#### Endpoints

Create the delivery as usual (`POST /partner/deliveries`, with
`files_expected` counting every file, whole or chunked). Then, for each large
file:

| Method | Path | Purpose |
|---|---|---|
| POST | `/api/v1/partner/deliveries/{id}/files/uploads` | Start (or resume) one file |
| GET | `/api/v1/partner/deliveries/{id}/files/uploads/{file id}` | Which chunks have arrived |
| PUT | `/api/v1/partner/deliveries/{id}/files/uploads/{file id}/chunks/{n}` | One sealed chunk, raw bytes |
| POST | `/api/v1/partner/deliveries/{id}/files/uploads/{file id}/complete` | All chunks sent: the file counts |
| DELETE | `/api/v1/partner/deliveries/{id}/files/uploads/{file id}` | Cancel an unfinished file |

```json
POST /api/v1/partner/deliveries/0f1e2d3c4b5a69788796a5b4c3d2e1f0/files/uploads

{
  "id": "a1b2c3d4e5f60718293a4b5c6d7e8f90",
  "kind": "document",
  "mime_type": "application/pdf",
  "size_bytes": 52428800,
  "name": {"ciphertext": "…", "nonce": "…", "wrapped_dek": "…"},
  "content_wrapped_dek": "<base64>",
  "stream_header": "<base64, 45 bytes>",
  "chunk_size": 1048576
}
→ {"file_id": "a1b2…8f90", "chunk_size": 1048576, "chunk_count": 50,
   "received": [], "complete": false, "expires_at": "…"}
```

- `name` is sealed exactly as for a whole file (context
  `dlv:<delivery id>|file:<file id>|name`).
- `content_wrapped_dek` is the file key (DEK) wrapped to the customer's
  public key with envelope v2, context
  `dlv:<delivery id>|file:<file id>|content`: the same wrap as a whole
  file's `content.wrapped_dek`, with no ciphertext of its own.
- Starting again with the same `id`, size and header returns the same
  upload with the chunks already `received`, so a lost answer is safe.
- `PUT …/chunks/{n}`: header `Content-Type: application/octet-stream`; the
  body is chunk `n` exactly (1 MiB + 16 bytes, the last one shorter).
  Sending the same chunk again is safe.
- `POST …/complete` answers `409 missing chunks: [...]` until every chunk has
  arrived. When the last expected file of the delivery is complete, the
  delivery becomes `pending` and appears in the customer's inbox. **Nothing
  of a delivery is visible to the customer before that.**
- An unfinished file is dropped, with its chunks, **24 hours** after it
  started (`expires_at`; calls on it then answer `410`). The delivery stays
  open, so you can send that file again.

#### Sealing a large file

1. Make a fresh 32-byte DEK, a fresh 32-byte salt and a fresh 7-byte prefix
   (secure random, never reused).
2. Header: `"TJS1" | 0x01 | 0x14 | salt | prefix` (45 bytes).
3. File key: `HKDF-SHA256(key = DEK, salt = salt,
   info = "tijori-stream-v1|" + context, length = 32)` with the content
   context above.
4. Chunk `n` (1 MiB of the file, the last one shorter; an empty file is one
   empty last chunk): AES-256-GCM with
   `nonce = prefix | n (4 bytes big-endian) | 0x01 if last else 0x00` and
   `aad = header`. Send `ciphertext | tag`.

Our Python reference is `tools/stream_v1.py` (`seal_stream`).
`python tools/partner_send.py send …` sends files over 10 MB this way
automatically, resuming from the chunks the server already has. It is
working sample code, not something to run in production as is.

#### Limits and retries

- 200 MB per file, 10 files per delivery (whole and chunked together).
- **Inbox limit:** a customer can have at most **300 MB** of undecided
  deliveries waiting, from all firms together. A file that would go over
  answers `409 inbox_full`. Space comes back when the customer accepts or
  rejects a delivery, or it expires.
- **Daily limit:** your firm can start at most **500 MB** of files a day
  (UTC), whole and chunked. Over it, `429 daily_limit` with `Retry-After`
  (seconds until the next UTC day). Cancelling or letting an unfinished file
  expire gives its bytes back; files that arrived don't.
- Both limits count a file's declared size when it starts.
- Chunk uploads use the chunk allowance (**600 per minute** per firm).
  On any other `429`, or a `5xx`, wait as `Retry-After` says and send the
  same chunk again.

#### Test values for large deliveries

Sealed to the customer test key (`11 × 32` bytes private, the same customer
key as the sharing test values). Plain byte `i` is `(i * 7 + 3) & 0xFF`. All
values are in `tests/fixtures/stream_v1_delivery_vectors.json`. Run
`python tools/partner_send.py delivery-test-chunks <folder>` to write the
sealed chunks as files. The app and the server check the same file in CI.

```
delivery id          abcdef0123456789abcdef0123456789
file id              0123456789abcdef0123456789abcdef
context              dlv:abcdef0123456789abcdef0123456789|file:0123456789abcdef0123456789abcdef|content
sender (one-off key) fTSkgV+muYJTXmCvO9m0lVaBYIDxZB/4HSt8iugmikQ=  (seed 21 × 32 bytes)
content_wrapped_dek  An00pIFfprmCU15grzvZtJVWgWCA8WQf+B0rfIroJopECgoKCgoKCgoKCgoKmglDszDMVu7JpCO3oOa0PawOggNKQs5CAcb2IlynWc76gKgCseaDijcDwfLGtSWU
→ dek                08 × 32 bytes
stream_header        VEpTMQEUDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwNDQ0NDQ0N
                     (salt 0c × 32 bytes, prefix 0d × 7 bytes)

A 13-byte file (one chunk, the last):
chunk 0        +mcJJUPn7cDwnSMf1sHs9iPy3fI1Pweseh5SNOY=
→ plain        SHA-256 da92597518961b4c9909e090fcb1e11200e76b57a936ad0c54b2c431f9058ec3

A 2,097,252-byte file (3 chunks: 1048592, 1048592, 116 bytes):
chunk SHA-256  27c0003ecd442751e6e07405e502a2a15ce646613fa3e4e1390d778ccb5c3f82
               ec07d5d935a5b20185226e26ae2921dfe6dc9d374bc47135e1533578d17a3ab0
               863fb40b1bddd307ba610c171fac879e82d7ce4b1812bb8cc279faed0fe8d35a
→ plain        SHA-256 86444a76243f4b755f7c834e2d4b4f22857ab0ae9bc931c18203b45279973d5e

Must fail to open: chunks 0 and 1 swapped; the last chunk left out; the
context with another file id; the last chunk opened without the last flag.
```

#### Errors for large deliveries

| Code | Meaning |
|---|---|
| 404 | Large deliveries are off on this server, or an unknown delivery or file |
| 409 | `declare stream-v1 in /partner/capabilities first`; `inbox_full`; `missing chunks: [...]`; duplicate id; delivery no longer accepting files; a finished file can't be cancelled |
| 410 | The delivery expired, or the unfinished file passed its 24 hours |
| 413 | File over 200 MB |
| 415 | File type not allowed |
| 422 | Wrong chunk length, unknown chunk number, unsupported `chunk_size`, or not a Tijori stream v1 header |
| 429 | `daily_limit` (wait for `Retry-After`), or too many chunk calls |

## Errors

| Code | Meaning |
|---|---|
| 401 | Missing, wrong or revoked API key |
| 403 | Category not allowed for your key, or the customer hasn't accepted your connection |
| 404 | Unknown Tijori ID, partner requests paused, or the customer blocked you |
| 409 | Duplicate id, delivery no longer accepting files, all files received |
| 410 | Delivery expired |
| 413 / 415 / 422 | Too large / file type not allowed / malformed or unknown code |
| 429 | Rate limited — honour `Retry-After` |

Every call is recorded in Tijori's tamper-evident audit log (without content).
