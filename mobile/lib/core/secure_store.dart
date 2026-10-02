import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Wraps the OS secure keystore/keychain (Android Keystore / iOS Keychain).
/// Private key material and tokens live here, never in plaintext app storage
/// (requirements R1.3, OWASP MASVS).
class SecureStore {
  SecureStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  static const _kPrivateKey = 'tijori.device.private_key';
  static const _kPublicKey = 'tijori.device.public_key';
  static const _kAccess = 'tijori.auth.access';
  static const _kRefresh = 'tijori.auth.refresh';

  Future<void> savePrivateKey(String b64) =>
      _storage.write(key: _kPrivateKey, value: b64);
  Future<String?> readPrivateKey() => _storage.read(key: _kPrivateKey);

  Future<void> savePublicKey(String b64) =>
      _storage.write(key: _kPublicKey, value: b64);
  Future<String?> readPublicKey() => _storage.read(key: _kPublicKey);

  Future<void> saveTokens(String access, String refresh) async {
    await _storage.write(key: _kAccess, value: access);
    await _storage.write(key: _kRefresh, value: refresh);
  }

  Future<String?> readAccess() => _storage.read(key: _kAccess);
  Future<String?> readRefresh() => _storage.read(key: _kRefresh);

  Future<void> wipe() => _storage.deleteAll();
}
