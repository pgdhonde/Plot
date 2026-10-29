import 'dart:typed_data';

import 'browser_keys_stub.dart'
    if (dart.library.js_interop) 'browser_keys_web.dart' as impl;

/// A trusted browser's saved root key (ADR-008 Part 2), kept by
/// web/tijori_keys.js: locked with a non-exportable Web Crypto key in the
/// browser's IndexedDB. Only used on the web.
abstract class BrowserKeys {
  /// The browser's own module on the web; unsupported elsewhere.
  factory BrowserKeys() => impl.platformBrowserKeys();

  Future<void> save(String userId, List<int> rootKey, String deviceId);

  /// The saved root key, or null if this browser keeps none.
  Future<Uint8List?> open(String userId);

  Future<String?> deviceId(String userId);

  Future<void> forget(String userId);

  /// Which account an email signed in as here (not secret).
  Future<void> rememberAccount(String email, String userId);

  Future<String?> account(String email);
}
