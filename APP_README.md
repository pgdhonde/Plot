# Tijori.ai — Full Application (Flutter client + FastAPI zero-knowledge backend)

This repository implements the Tijori.ai **Secure Family Information, Continuity
& Support Platform** from the spec in `.kiro/specs/tijori-platform/`.

| Component | Path | Status |
|---|---|---|
| **Backend** (FastAPI, zero-knowledge) | [`backend/`](backend/) | Runnable · **22 tests pass** |
| **Mobile client** (Flutter) | [`mobile/`](mobile/) | `flutter analyze` clean · **3 crypto tests pass** |
| Spec (requirements/design/tasks) | [`.kiro/specs/tijori-platform/`](.kiro/specs/tijori-platform/) | — |

## How zero-knowledge works end-to-end

1. **On the device** (Flutter), the app generates an X25519 key pair and derives
   a KEK with Argon2id. The private key is stored in the OS secure keystore.
2. Each sensitive field is encrypted with **AES-256-GCM** under a fresh random
   **per-object DEK** and a unique 96-bit nonce. The DEK is **envelope-wrapped**
   to a recipient public key (ECDH + HKDF).
3. The device sends the backend only: `{public_key, kdf_salt, wrapped_private}`
   at key registration, and `{ciphertext, nonce, wrapped_dek}` per field.
4. **The server stores ciphertext and wrapped keys only.** It can authorize,
   share and move data, but can never decrypt it. Tests assert plaintext never
   lands server-side and that an admin/DB view sees only ciphertext.
5. **Sharing** re-wraps a field's DEK to the recipient's public key on the
   owner's device; **revocation** deletes the recipient's wrapped DEK.

## What's implemented

- 26 interconnected categories (from the prototype), grouped by life pillar.
- Multi-family membership; server-side RBAC + ABAC (client never trusted for
  family/role/ownership).
- Zero-knowledge records with per-field envelope encryption.
- Granular sharing + revocation; emergency access (time-delay / approval).
- Guided flows with an authority gate; consent ledger; DPDP export/erase;
  AI privacy gateway (no protected plaintext without consent); hash-chained
  tamper-evident audit log.
- Flutter screens: login/register, dashboard with readiness, Kya Hai
  categories, category → records, add record (encrypts on device), record
  detail (decrypts on device).

## Run it

```bash
# 1) Backend
cd backend
uv venv --python 3.12 .venv
uv pip install -e ".[dev]"
.venv/bin/pytest                     # 22 tests
.venv/bin/uvicorn app.main:app       # http://127.0.0.1:8000  (/docs, /health)

# 2) Mobile (needs the Flutter SDK on your machine)
cd ../mobile
flutter pub get
flutter test                         # crypto round-trip + sharing
flutter run --dart-define=TIJORI_API=http://10.0.2.2:8000   # Android emulator
```

See [`backend/README.md`](backend/README.md) and
[`mobile/README.md`](mobile/README.md) for details.

> Note: the backend's reference crypto is an authenticated-encryption stand-in
> so it runs without native deps; the Flutter client uses real AES-256-GCM +
> X25519. The stored data shape is identical, so the server is exercised
> faithfully by the test suite.
