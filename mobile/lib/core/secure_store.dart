import 'package:flutter/foundation.dart' show visibleForTesting;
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
    _kDeviceWrappedUrk,
    _kDeviceWrappedUrkNonce,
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

  /// Legacy: the raw root key. Only read to migrate it (ADR-005 F3).
  static const _kUserRootKey =
      'tijori.crypto.user_root_key';

  /// The root key locked with this device's key (ADR-005 F3).
  static const _kDeviceWrappedUrk =
      'tijori.crypto.device_wrapped_urk';

  static const _kDeviceWrappedUrkNonce =
      'tijori.crypto.device_wrapped_urk_nonce';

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
  // User Root Key (ADR-005 F3)
  // ---------------------------------------------------------------------------

  /// Legacy raw root key, kept by versions before ADR-005 F3. Read only to
  /// migrate it to the device-locked copy, then deleted.
  Future<String?> readUserRootKey() {
    return _storage.read(
      key: _scoped(_kUserRootKey),
    );
  }

  @visibleForTesting
  Future<void> saveLegacyUserRootKey(String b64) =>
      _storage.write(key: _scoped(_kUserRootKey), value: b64);

  Future<void> deleteUserRootKey() =>
      _storage.delete(key: _scoped(_kUserRootKey));

  /// The root key locked with this device's key: only that key opens it.
  Future<void> saveDeviceWrappedUrk(String ciphertext, String nonce) async {
    await _storage.write(key: _scoped(_kDeviceWrappedUrk), value: ciphertext);
    await _storage.write(key: _scoped(_kDeviceWrappedUrkNonce), value: nonce);
  }

  Future<({String ciphertext, String nonce})?> readDeviceWrappedUrk() async {
    final c = await _storage.read(key: _scoped(_kDeviceWrappedUrk));
    final n = await _storage.read(key: _scoped(_kDeviceWrappedUrkNonce));
    if (c == null || n == null) return null;
    return (ciphertext: c, nonce: n);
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
        await readDeviceWrappedUrk() ?? await readUserRootKey();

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

  /// Where the user says their Emergency Kit is kept ("Bank locker").
  /// A reminder for them only; never the codes, never sent anywhere.
  Future<void> saveKitLocation(String where) =>
      _storage.write(key: _scoped('kit.where'), value: where);

  Future<String?> readKitLocation() => _storage.read(key: _scoped('kit.where'));

  /// Whether to offer sharing with the family straight after adding a
  /// record (per account, on this device). True until the user says no.
  Future<void> saveAskShareAfterAdd(bool ask) => _storage.write(
      key: _scoped('settings.askShareAfterAdd'), value: ask ? '1' : '0');

  Future<bool> readAskShareAfterAdd() async =>
      await _storage.read(key: _scoped('settings.askShareAfterAdd')) != '0';

  /// Which account an email signed in as on this device (not secret): lets
  /// sign-in find this device's ID before it knows the account (ADR-007).
  /// Whether the vault doors play sounds on this device (not per account:
  /// they play before anyone is signed in). Null until the user chooses.
  Future<void> saveDoorSounds(bool on) =>
      _storage.write(key: 'tijori.settings.doorSounds', value: on ? '1' : '0');

  Future<bool?> readDoorSounds() async =>
      switch (await _storage.read(key: 'tijori.settings.doorSounds')) {
        '1' => true,
        '0' => false,
        _ => null,
      };

  /// Until when "Not now" keeps an optional app update quiet (per device,
  /// not secret).
  Future<void> saveUpdateSnoozedUntil(DateTime until) => _storage.write(
      key: 'tijori.update.snoozedUntil', value: until.toUtc().toIso8601String());

  Future<DateTime?> readUpdateSnoozedUntil() async =>
      DateTime.tryParse(await _storage.read(key: 'tijori.update.snoozedUntil') ?? '');

  /// Signup consents not yet recorded on the server (JSON), kept so they
  /// are sent at the next sign-in if recording failed. Unscoped: chosen
  /// before the account exists.
  Future<void> savePendingConsents(String? json) =>
      _storage.write(key: 'tijori.signup.pendingConsents', value: json);

  Future<String?> readPendingConsents() =>
      _storage.read(key: 'tijori.signup.pendingConsents');

  Future<void> saveUserIdForEmail(String email, String userId) => _storage
      .write(key: 'tijori.account.${email.toLowerCase()}', value: userId);

  Future<String?> readUserIdForEmail(String email) =>
      _storage.read(key: 'tijori.account.${email.toLowerCase()}');

  /// Other people's account keys as first seen (ADR-005 F2), per account.
  /// [who] is "user:<id>" or "email:<address>".
  Future<void> savePinnedKey(String who, String keyB64) =>
      _storage.write(key: _scoped('pin.$who'), value: keyB64);

  Future<String?> readPinnedKey(String who) =>
      _storage.read(key: _scoped('pin.$who'));

  /// The highest signed device-list version seen (ADR-007): an older one
  /// from the server is refused.
  Future<void> saveDeviceListVersion(int version) =>
      _storage.write(key: _scoped('devices.version'), value: '$version');

  Future<int> readDeviceListVersion() async =>
      int.tryParse(await _storage.read(key: _scoped('devices.version')) ?? '') ??
      0;

  /// People this account confirmed in person or on a call (ADR-007).
  Future<void> saveConfirmation(String userId, String json) =>
      _storage.write(key: _scoped('confirmed.$userId'), value: json);

  Future<String?> readConfirmation(String userId) =>
      _storage.read(key: _scoped('confirmed.$userId'));

  /// A confirm check didn't match: sharing with that person stays paused
  /// until they're confirmed again.
  Future<void> setConfirmPaused(String userId, bool paused) => paused
      ? _storage.write(key: _scoped('confirm.paused.$userId'), value: '1')
      : _storage.delete(key: _scoped('confirm.paused.$userId'));

  Future<bool> readConfirmPaused(String userId) async =>
      await _storage.read(key: _scoped('confirm.paused.$userId')) != null;

  /// Whether the "confirm before you share" question was asked for a person.
  Future<void> markAskedBeforeSharing(String userId) =>
      _storage.write(key: _scoped('confirm.asked.$userId'), value: '1');

  Future<bool> askedBeforeSharing(String userId) async =>
      await _storage.read(key: _scoped('confirm.asked.$userId')) != null;

  /// Password-check settings (ADR-009), per account, on this device.
  Future<void> savePasswordChecks(String json) =>
      _storage.write(key: _scoped('lock.checks'), value: json);

  Future<String?> readPasswordChecks() =>
      _storage.read(key: _scoped('lock.checks'));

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
      key: _scoped(_kDeviceWrappedUrk),
    );

    await _storage.delete(
      key: _scoped(_kDeviceWrappedUrkNonce),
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
/// Keeps everything in memory only: nothing is written to the browser, and
/// closing the tab forgets it all (ADR-008, web Part 1).
class MemorySecureStorage extends FlutterSecureStorage {
  MemorySecureStorage();

  final _values = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _values[key];

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _values.containsKey(key);

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _values.remove(key);

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      Map.of(_values);

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _values.clear();
}
