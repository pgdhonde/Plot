# Tijori.ai Backend (FastAPI, zero-knowledge)

A runnable implementation of the Tijori.ai zero-knowledge Family Information,
Continuity & Support Platform API, following `.kiro/specs/tijori-platform/`.

## What it demonstrates

- **Zero-knowledge storage** — the server stores only ciphertext, public keys and
  *wrapped* (opaque) private-key/DEK blobs. It never holds plaintext keys, DEKs
  or user content. Tests assert plaintext never lands server-side.
- **On-device key model** — `/keys` accepts a public key, KDF salt and a wrapped
  private blob; the private key never leaves the device in plaintext.
- **Per-object envelope encryption** — each field has its own DEK; sharing
  re-wraps that DEK to the recipient's public key.
- **Server-side RBAC + ABAC** — family membership, ownership and roles come from
  server state only; client-supplied family/role/ownership is never trusted.
- **26 interconnected categories** served as reference data (from the prototype).
- **Granular sharing + revocation**, **emergency access** (time-delay / approval),
  **guided flows** with an authority gate, **consent ledger**, **DPDP export/erase**,
  an **AI privacy gateway** (no protected plaintext without consent), and a
  **hash-chained tamper-evident audit log**.

> The reference crypto in `app/crypto/envelope.py` is an authenticated-encryption
> *stand-in* so the server runs anywhere without native crypto deps. The stored
> shape (ciphertext, nonce, wrapped_dek, key_version) is identical to the
> production AES-256-GCM + ECC P-256 scheme used by the Flutter client, so the
> server code and schemas are exercised faithfully.

## Run

```bash
cd backend
uv venv --python 3.12 .venv
uv pip install -e ".[dev]"
.venv/bin/uvicorn app.main:app --reload      # http://127.0.0.1:8000
#   docs at /docs ; health at /health
```

## Test

```bash
.venv/bin/pytest            # 22 tests
```

## Layout

```
app/
  core/        config, db, security (JWT + bcrypt)
  crypto/      envelope.py (reference client crypto + audit hash-chain)
  models/      SQLAlchemy models (design.md §3)
  schemas/     Pydantic request/response models
  services/    categories (26), authz (RBAC+ABAC), audit (hash-chain)
  api/         auth, families, categories, records, sharing, emergency, flows, privacy
tests/         auth/keys, zero-knowledge records, authz+sharing, flows+privacy
```

Default storage is SQLite (`tijori.db`) for portability; set
`TIJORI_DATABASE_URL` to a PostgreSQL DSN for production.
