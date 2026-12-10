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
10 MB each; images (JPEG, PNG, WebP, HEIC), PDF and voice notes (audio/mp4).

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
