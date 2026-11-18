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

- **Encrypted attachments** — bills, deeds and photos are encrypted on the
  device (file name and content separately) and limited to images/PDFs up to
  10 MB. Bill text is read on the phone (ML Kit), never on the server.
- **Vendor document delivery** — builders, banks, insurers send encrypted
  documents to a customer's opt-in Tijori ID; the customer accepts them from
  an inbox. See [PARTNER_API.md](PARTNER_API.md).

## Production configuration

Set `TIJORI_ENVIRONMENT=production`. The app then **refuses to start** unless
`TIJORI_JWT_SECRET` (32+ chars) and `TIJORI_CORS_ORIGINS` (explicit origins)
are set (and, as everywhere, a PostgreSQL `TIJORI_DATABASE_URL`). The 2Factor
key is needed too unless `TIJORI_SMS_ENABLED=false` (email-only signup, and
recovery by email code plus a backup code, until the SMS template is
DLT-approved; the app asks `GET /api/v1/auth/options` and hides the mobile
steps).

Consent ledger (ADR-015): `TIJORI_CONSENT_SUBJECT_SECRET` (32+ chars) is
required in production. It makes each consent row's one-way code from the
person's email; **set it once and never change it**, or old codes can't be
recomputed for a dispute. `TIJORI_CONSENT_RETENTION_YEARS` is the legal
retention period (0 = keep for ever, the default until the legal adviser
sets it). Operator commands: `python -m app.cli consent-verify` (checks the
chain), `python -m app.cli consent-purge` (removes rows past retention),
`python -m app.tools.consent_outdated [--count]` (accounts on an older
Privacy Notice, to email them).

Behind a hosting proxy (Render), set `TIJORI_TRUSTED_PROXY_HOPS=1` so the
per-visitor limits see each visitor's address rather than the proxy's. Only
the entry the proxy itself added is used; anything the visitor sent is
ignored. Don't set it where the backend can be reached without the proxy. API docs
are disabled and HSTS is sent. Build with `docker build -t tijori-backend .`
(non-root image).

## Database (PostgreSQL only)

Tijori runs on PostgreSQL only, in every environment; the backend refuses to
start without a PostgreSQL `TIJORI_DATABASE_URL`. Create a login, the
database and a separate test database (as the `postgres` user in `psql`):

```sql
CREATE USER tijori WITH PASSWORD '<password>';
CREATE DATABASE tijori OWNER tijori;
CREATE DATABASE tijori_test OWNER tijori;
```

Then in `backend/.env` (not in git; write `@` in the password as `%40`):

```
TIJORI_DATABASE_URL=postgresql+psycopg://tijori:<password>@localhost:5432/tijori
TIJORI_TEST_DATABASE_URL=postgresql+psycopg://tijori:<password>@localhost:5432/tijori_test
```

The backend creates its tables at startup. The tests use only the test
database and empty it before every test; they refuse a database whose name
doesn't end in `_test`.

## Run

```bash
cd backend
uv venv --python 3.12 .venv
uv pip install --require-hashes -r requirements-dev.lock
uv pip install --no-deps -e .
.venv/bin/uvicorn app.main:app --reload      # http://127.0.0.1:8000
#   docs at /docs ; health at /health
```

## Dependencies (pinned — ADR-010)

`requirements.lock` (server + Postgres; used by the Docker image) and
`requirements-dev.lock` (plus test and CI tools; used by CI) pin every package
with checksums. CI and Docker install them with `--require-hashes`, so nothing
is resolved at build time.

To update, edit `pyproject.toml` if needed, then regenerate both files. The
`--exclude-newer` date keeps out releases younger than two weeks (set it to two
weeks before today); a security fix may be let through for one package with
`--exclude-newer-package NAME=<today>` plus `--upgrade-package NAME`:

```bash
uv pip compile pyproject.toml --extra postgres --universal --python-version 3.12 \
  --generate-hashes --exclude-newer YYYY-MM-DD --no-header -o requirements.lock
uv pip compile pyproject.toml --extra postgres --extra dev --universal --python-version 3.12 \
  --generate-hashes --exclude-newer YYYY-MM-DD --no-header -o requirements-dev.lock
```

Then run the tests and `pip-audit` before committing. Dependabot also proposes
updates weekly.

## Test

```bash
.venv/bin/pytest      # needs TIJORI_TEST_DATABASE_URL (see Database)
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

Storage is PostgreSQL (see Database).
