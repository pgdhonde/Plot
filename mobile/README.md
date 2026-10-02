# Tijori.ai Mobile (Flutter, zero-knowledge client)

The Flutter client for the Tijori.ai platform. Sensitive data is encrypted
**on the device** before it is sent to the backend; the server only ever
stores ciphertext and wrapped keys.

## Zero-knowledge on the device

- `core/crypto_service.dart` — generates the device key pair (X25519),
  derives a KEK with Argon2id, encrypts fields with **AES-256-GCM** using a
  unique per-object DEK and a unique 96-bit nonce, and envelope-wraps each DEK
  to a recipient public key (ECDH + HKDF). Decryption happens only on device.
- `core/secure_store.dart` — persists the private key and tokens in the OS
  secure keystore/keychain (`flutter_secure_storage`), never in plaintext.
- The backend receives only `{public_key, kdf_salt, wrapped_private_key}` at
  key registration and `{ciphertext, nonce, wrapped_dek}` per field.

## Screens (mirroring the prototype)

- Login / register (sets up the device key on first use)
- Home dashboard with information-readiness score
- Kya Hai — the 26 categories grouped by life pillar
- Category detail → record list
- Add record (encrypts fields on-device)
- Record detail (decrypts fields on-device for display)

## Run

```bash
cd mobile
flutter pub get
flutter test          # crypto round-trip + sharing tests
flutter run           # on an emulator/device

# Point the client at your backend (Android emulator default is 10.0.2.2):
flutter run --dart-define=TIJORI_API=http://10.0.2.2:8000
```

> The backend lives in `../backend`. Start it first (`uvicorn app.main:app`).

## Layout

```
lib/
  core/      crypto_service, secure_store, api_client
  models/    data models
  state/     app_state (ChangeNotifier controller)
  screens/   login, home_shell, dashboard, categories,
             category_detail, add_record, record_detail
  theme.dart
test/        crypto_service_test.dart
```
