import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure local storage.
///
/// Authentication and encryption material are intentionally separated.
///
/// Logout clears authentication tokens only.
///
/// Encryption material stays on the trusted device unless the user explicitly
/// removes the device / wipes local crypto data.
class SecureStore {
  SecureStore([
    FlutterSecureStorage? storage,
  ]) : _storage =
            storage ??
                // v11 always uses Android Keystore-backed AES-GCM; the old
                // EncryptedSharedPreferences option no longer exists.
                const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Encryption keys are stored per account, so two people using the same
  /// device never pick up each other's keys. Set after sign-in.
  String? _userId;

  void scopeToUser(String? userId) => _userId = userId;

  String _scoped(String key) => _userId == null ? key : 'u.$_userId.$key';

  static const _identityKeys = [
    _kCryptoVersion,
    _kUserRootKey,
    _kAccountPublicKey,
    _kAccountEncryptedPrivateKey,
    _kAccountPrivateKeyNonce,
    _kDeviceId,
    _kDevicePrivateKey,
    _kDevicePublicKey,
  ];

  /// Public key of an identity saved before keys were stored per account.
  Future<String?> readUnscopedAccountPublicKey() =>
      _storage.read(key: _kAccountPublicKey);

  /// Moves an identity saved before per-account storage under the current
  /// account. Call only after confirming it belongs to this account.
  Future<void> adoptUnscopedIdentity() async {
    if (_userId == null) return;
    for (final key in _identityKeys) {
      final value = await _storage.read(key: key);
      if (value == null) continue;
      if (await _storage.read(key: _scoped(key)) == null) {
        await _storage.write(key: _scoped(key), value: value);
      }
      await _storage.delete(key: key);
    }
  }

  // ---------------------------------------------------------------------------
  // Authentication
  // ---------------------------------------------------------------------------

  static const _kAccess =
      'tijori.auth.access';

  static const _kRefresh =
      'tijori.auth.refresh';

  // ---------------------------------------------------------------------------
  // V2 account crypto
  // ---------------------------------------------------------------------------

  static const _kCryptoVersion =
      'tijori.crypto.version';

  static const _kUserRootKey =
      'tijori.crypto.user_root_key';

  static const _kAccountPublicKey =
      'tijori.crypto.account.public_key';

  static const _kAccountEncryptedPrivateKey =
      'tijori.crypto.account.encrypted_private_key';

  static const _kAccountPrivateKeyNonce =
      'tijori.crypto.account.private_key_nonce';

  // ---------------------------------------------------------------------------
  // Device crypto
  // ---------------------------------------------------------------------------

  static const _kDeviceId =
      'tijori.crypto.device.id';

  static const _kDevicePrivateKey =
      'tijori.crypto.device.private_key';

  static const _kDevicePublicKey =
      'tijori.crypto.device.public_key';

  // ---------------------------------------------------------------------------
  // Legacy V1
  // ---------------------------------------------------------------------------

  static const _kLegacyPrivateKey =
      'tijori.device.private_key';

  static const _kLegacyPublicKey =
      'tijori.device.public_key';

  // ---------------------------------------------------------------------------
  // Auth
  // ---------------------------------------------------------------------------

  Future<void> saveTokens(
    String access,
    String refresh,
  ) async {
    await _storage.write(
      key: _kAccess,
      value: access,
    );

    await _storage.write(
      key: _kRefresh,
      value: refresh,
    );
  }

  Future<String?> readAccess() {
    return _storage.read(
      key: _kAccess,
    );
  }

  Future<String?> readRefresh() {
    return _storage.read(
      key: _kRefresh,
    );
  }

  /// Logout should call this.
  ///
  /// Encryption identity remains on the trusted device.
  Future<void> clearSession() async {
    await _storage.delete(
      key: _kAccess,
    );

    await _storage.delete(
      key: _kRefresh,
    );
  }

  // ---------------------------------------------------------------------------
  // Crypto version
  // ---------------------------------------------------------------------------

  Future<void> saveCryptoVersion(
    int version,
  ) {
    return _storage.write(
      key: _scoped(_kCryptoVersion),
      value: version.toString(),
    );
  }

  Future<int?> readCryptoVersion() async {
    final value =
        await _storage.read(
      key: _scoped(_kCryptoVersion),
    );

    if (value == null) {
      return null;
    }

    return int.tryParse(value);
  }

  // ---------------------------------------------------------------------------
  // User Root Key
  // ---------------------------------------------------------------------------

  Future<void> saveUserRootKey(
    String b64,
  ) {
    return _storage.write(
      key: _scoped(_kUserRootKey),
      value: b64,
    );
  }

  Future<String?> readUserRootKey() {
    return _storage.read(
      key: _scoped(_kUserRootKey),
    );
  }

  // ---------------------------------------------------------------------------
  // Account encryption identity
  // ---------------------------------------------------------------------------

  Future<void> saveAccountPublicKey(
    String b64,
  ) {
    return _storage.write(
      key: _scoped(_kAccountPublicKey),
      value: b64,
    );
  }

  Future<String?> readAccountPublicKey() {
    return _storage.read(
      key: _scoped(_kAccountPublicKey),
    );
  }

  Future<void>
      saveAccountEncryptedPrivateKey(
    String b64,
  ) {
    return _storage.write(
      key: _scoped(_kAccountEncryptedPrivateKey),
      value: b64,
    );
  }

  Future<String?>
      readAccountEncryptedPrivateKey() {
    return _storage.read(
      key: _scoped(_kAccountEncryptedPrivateKey),
    );
  }

  Future<void>
      saveAccountPrivateKeyNonce(
    String b64,
  ) {
    return _storage.write(
      key: _scoped(_kAccountPrivateKeyNonce),
      value: b64,
    );
  }

  Future<String?>
      readAccountPrivateKeyNonce() {
    return _storage.read(
      key: _scoped(_kAccountPrivateKeyNonce),
    );
  }

  // ---------------------------------------------------------------------------
  // Device identity
  // ---------------------------------------------------------------------------

  Future<void> saveDeviceId(
    String value,
  ) {
    return _storage.write(
      key: _scoped(_kDeviceId),
      value: value,
    );
  }

  Future<String?> readDeviceId() {
    return _storage.read(
      key: _scoped(_kDeviceId),
    );
  }

  Future<void> saveDevicePrivateKey(
    String b64,
  ) {
    return _storage.write(
      key: _scoped(_kDevicePrivateKey),
      value: b64,
    );
  }

  Future<String?> readDevicePrivateKey() {
    return _storage.read(
      key: _scoped(_kDevicePrivateKey),
    );
  }

  Future<void> saveDevicePublicKey(
    String b64,
  ) {
    return _storage.write(
      key: _scoped(_kDevicePublicKey),
      value: b64,
    );
  }

  Future<String?> readDevicePublicKey() {
    return _storage.read(
      key: _scoped(_kDevicePublicKey),
    );
  }

  // ---------------------------------------------------------------------------
  // Crypto identity checks
  // ---------------------------------------------------------------------------

  Future<bool> hasLocalCryptoIdentity() async {
    final urk =
        await readUserRootKey();

    final encryptedPrivate =
        await readAccountEncryptedPrivateKey();

    final nonce =
        await readAccountPrivateKeyNonce();

    final publicKey =
        await readAccountPublicKey();

    return urk != null &&
        encryptedPrivate != null &&
        nonce != null &&
        publicKey != null;
  }

  // ---------------------------------------------------------------------------
  // Family plan (setup answers) — kept on this device only, per account
  // ---------------------------------------------------------------------------

  String _planKey(String familyId) => _scoped('plan.$familyId');

  Future<void> saveFamilyPlan(String familyId, String json) =>
      _storage.write(key: _planKey(familyId), value: json);

  Future<String?> readFamilyPlan(String familyId) =>
      _storage.read(key: _planKey(familyId));

  /// Removes this account's setup answers for every family.
  Future<void> deleteFamilyPlans() async {
    final prefix = _scoped('plan.');
    for (final key in (await _storage.readAll()).keys) {
      if (key.startsWith(prefix)) await _storage.delete(key: key);
    }
  }

  // ---------------------------------------------------------------------------
  // Explicit device wipe
  // ---------------------------------------------------------------------------

  /// Remove ONLY encryption identity from this device.
  ///
  /// Do not use this for ordinary logout.
  Future<void> wipeCryptoIdentity() async {
    await _storage.delete(
      key: _scoped(_kCryptoVersion),
    );

    await _storage.delete(
      key: _scoped(_kUserRootKey),
    );

    await _storage.delete(
      key: _scoped(_kAccountPublicKey),
    );

    await _storage.delete(
      key: _scoped(_kAccountEncryptedPrivateKey),
    );

    await _storage.delete(
      key: _scoped(_kAccountPrivateKeyNonce),
    );

    await _storage.delete(
      key: _scoped(_kDeviceId),
    );

    await _storage.delete(
      key: _scoped(_kDevicePrivateKey),
    );

    await _storage.delete(
      key: _scoped(_kDevicePublicKey),
    );
  }

  /// Full local wipe.
  ///
  /// Use only for explicit "Remove this device" / destructive reset.
  Future<void> wipeAll() {
    return _storage.deleteAll();
  }

  // ---------------------------------------------------------------------------
  // Legacy V1 compatibility
  // ---------------------------------------------------------------------------

  Future<void> savePrivateKey(
    String b64,
  ) {
    return _storage.write(
      key: _kLegacyPrivateKey,
      value: b64,
    );
  }

  Future<String?> readPrivateKey() {
    return _storage.read(
      key: _kLegacyPrivateKey,
    );
  }

  Future<void> savePublicKey(
    String b64,
  ) {
    return _storage.write(
      key: _kLegacyPublicKey,
      value: b64,
    );
  }

  Future<String?> readPublicKey() {
    return _storage.read(
      key: _kLegacyPublicKey,
    );
  }
}