# Tijori Partner API — sending documents to a customer's Tijori

For builders, banks, insurers and utilities who want to deliver documents
(e.g. a sale deed at flat handover) straight into a customer's Tijori instead
of by email.

## How it works

1. **The customer opts in.** In the app (Inbox → *Create my Tijori ID*) they
   get an ID like `TJ-7K4P9-2QXMA` and give it to you. They can replace or
   turn it off at any time; old IDs stop working immediately.
2. **You fetch their public key** for that ID.
3. **You encrypt each field on your side** to that key. Tijori's servers only
   ever receive ciphertext — not even Tijori can read what you send.
4. **The customer reviews it** in their inbox and saves it or rejects it.
   Undecided deliveries expire after 30 days.

## Getting access

Partners are onboarded manually after verification. Tijori issues an API key
(`tpk_…`), shown once, scoped to the categories you may deliver into (e.g. a
builder: `property`, `legal`). Store it in a secret manager; never in an app
or web page. Ask us to revoke it if it may have leaked.

```bash
# operator side
python -m app.cli create-partner "Lodha Group" builder property legal
python -m app.cli revoke-partner <partner_id>
```

## Endpoints

All requests: HTTPS, header `X-Tijori-Partner-Key: tpk_…`.
Limit: 60 requests/minute per partner.

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/v1/partner/recipients/{tijori_id}/key` | Customer's X25519 public key (base64) |
| POST | `/api/v1/partner/deliveries` | Deliver sealed fields. Requires `Idempotency-Key` header |

```json
POST /api/v1/partner/deliveries
Idempotency-Key: 6f1c2a90-handover-1203

{
  "tijori_id": "TJ-7K4P9-2QXMA",
  "category": "legal",
  "subtype_meta": "Property documents",
  "title_meta": "Sale deed",
  "fields": [
    {"field_key": "Document name", "ciphertext": "…", "nonce": "…",
     "wrapped_dek": "…", "key_version": 1}
  ]
}
```

`title_meta`, `subtype_meta` and `field_key` are visible before decryption —
never put personal data in them. Retrying with the same `Idempotency-Key`
returns the original delivery instead of a duplicate.

Limits: 40 fields, 64 KB per field, 256 KB per request.

## Encryption (required)

Per field — must match exactly; see `tools/partner_send.py` for a working
reference, which is tested against the app's decryption in CI:

```
dek         = 32 random bytes
ciphertext  = AES-256-GCM(dek, nonce[12], utf8(value))          → ct ‖ tag
shared      = X25519(ephemeral_private, recipient_public)
kek         = HKDF-SHA256(shared, salt="tijori", info="tijori-dek-wrap-v1", len=32)
wrapped_dek = ephemeral_public[32] ‖ wnonce[12] ‖ AES-256-GCM(kek, wnonce, dek)
```

Use a fresh DEK and nonces for every field. Base64 everything (standard,
padded).

## Errors

| Code | Meaning |
|---|---|
| 401 | Missing, wrong or revoked API key |
| 403 | Category not allowed for your key |
| 404 | Unknown or turned-off Tijori ID |
| 413 / 422 | Too large / malformed (e.g. not base64) |
| 429 | Rate limited — honour `Retry-After` |

Every call is recorded in Tijori's tamper-evident audit log (without content).
