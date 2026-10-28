import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';

/// The root key as the app keeps it (ADR-005 F3): opened from the copy
/// locked with this device's key. Throws if there is no such copy.
Future<Uint8List> openStoredRootKey(
    SecureStore store, CryptoService crypto) async {
  final wrapped = await store.readDeviceWrappedUrk();
  final device = await X25519()
      .newKeyPairFromSeed(base64Decode((await store.readDevicePrivateKey())!));
  return crypto.unwrapSecretForRecipient(
    wrapped: wrapped!.ciphertext,
    nonce: wrapped.nonce,
    recipientKeyPair: device,
  );
}

/// Everything in (mock) secure storage, as `key: value` lines.
Future<List<String>> storedEntries() async => [
      for (final e in (await const FlutterSecureStorage().readAll()).entries)
        '${e.key}: ${e.value}',
    ];
