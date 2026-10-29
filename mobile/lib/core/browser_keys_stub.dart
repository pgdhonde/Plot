import 'dart:typed_data';

import 'browser_keys.dart';

/// The apps keep their keys in platform secure storage, never here.
BrowserKeys platformBrowserKeys() => _Unsupported();

class _Unsupported implements BrowserKeys {
  Never _no() => throw UnsupportedError('Browser keys are only on the web');

  @override
  Future<void> save(String userId, List<int> rootKey, String deviceId) =>
      _no();
  @override
  Future<Uint8List?> open(String userId) => _no();
  @override
  Future<String?> deviceId(String userId) => _no();
  @override
  Future<void> forget(String userId) => _no();
  @override
  Future<void> rememberAccount(String email, String userId) => _no();
  @override
  Future<String?> account(String email) => _no();
}
