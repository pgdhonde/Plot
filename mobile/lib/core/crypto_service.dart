import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Client-side zero-knowledge cryptography.
///
/// V2 architecture:
///
/// LOGIN PASSWORD
///     -> authentication only
///
/// USER ROOT KEY (URK)
///     -> random 256-bit client-generated key
///     -> protects account private key
///
/// ACCOUNT X25519 KEY
///     -> long-term user encryption identity
///
/// DEVICE X25519 KEY
///     -> unique key pair for each trusted device
///
/// RECOVERY KEY
///     -> random 256-bit secret held by user
///     -> wraps URK for lost-device recovery
///
/// RECORD DATA
///     -> fresh AES-256-GCM DEK per field
///     -> DEK wrapped with X25519 + HKDF-SHA256 + AES-256-GCM
class CryptoService {
  final AesGcm _aead = AesGcm.with256bits();
  final X25519 _kem = X25519();
  final Random _rng = Random.secure();

  // ---------------------------------------------------------------------------
  // Randomness / keys
  // ---------------------------------------------------------------------------

  Uint8List randomBytes(int length) {
    return Uint8List.fromList(
      List<int>.generate(
        length,
        (_) => _rng.nextInt(256),
      ),
    );
  }

  /// Generate an X25519 key pair.
  Future<SimpleKeyPair> generateKeyPair() {
    return _kem.newKeyPair();
  }

  /// Generate the 256-bit User Root Key.
  ///
  /// This key is NEVER derived from the login password.
  Future<SecretKey> generateUserRootKey() async {
    return SecretKey(randomBytes(32));
  }

  /// Generate independent 256-bit recovery key.
  ///
  /// The raw recovery key must NEVER be uploaded to the server.
  Future<SecretKey> generateRecoveryKey() async {
    return SecretKey(randomBytes(32));
  }

  // ---------------------------------------------------------------------------
  // Recovery-key encoding
  // ---------------------------------------------------------------------------

  /// Convert recovery key into a printable string.
  ///
  /// Example:
  /// abcdefgh-ijklmnop-...
  Future<String> recoveryKeyToString(
    SecretKey recoveryKey,
  ) async {
    final bytes = await recoveryKey.extractBytes();

    final encoded = base64UrlEncode(bytes).replaceAll('=', '');

    final parts = <String>[];

    for (var i = 0; i < encoded.length; i += 8) {
      final end =
          (i + 8 < encoded.length) ? i + 8 : encoded.length;

      parts.add(encoded.substring(i, end));
    }

    return parts.join('-');
  }

  /// Convert printable recovery key back into SecretKey.
  SecretKey recoveryKeyFromString(String value) {
    var cleaned = value
        .replaceAll('-', '')
        .replaceAll(' ', '')
        .trim();

    while (cleaned.length % 4 != 0) {
      cleaned += '=';
    }

    final bytes = base64Url.decode(cleaned);

    if (bytes.length != 32) {
      throw const FormatException(
        'Invalid recovery key length',
      );
    }

    return SecretKey(bytes);
  }

  // ---------------------------------------------------------------------------
  // Generic AES-256-GCM secret encryption
  // ---------------------------------------------------------------------------

  /// Encrypt arbitrary secret bytes using AES-256-GCM.
  ///
  /// Used for:
  /// - Account private key encrypted by URK
  /// - URK encrypted by Recovery Key
  Future<WrappedSecret> encryptSecret({
    required SecretKey wrappingKey,
    required List<int> plaintext,
  }) async {
    final nonce = randomBytes(12);

    final box = await _aead.encrypt(
      plaintext,
      secretKey: wrappingKey,
      nonce: nonce,
    );

    return WrappedSecret(
      ciphertext: base64Encode([
        ...box.cipherText,
        ...box.mac.bytes,
      ]),
      nonce: base64Encode(nonce),
    );
  }

  /// Decrypt a secret encrypted by [encryptSecret].
  Future<Uint8List> decryptSecret({
    required SecretKey wrappingKey,
    required String ciphertext,
    required String nonce,
  }) async {
    final raw = base64Decode(ciphertext);

    if (raw.length < 16) {
      throw StateError(
        'Invalid encrypted secret',
      );
    }

    final cipherText =
        raw.sublist(0, raw.length - 16);

    final mac = Mac(
      raw.sublist(raw.length - 16),
    );

    final clear = await _aead.decrypt(
      SecretBox(
        cipherText,
        nonce: base64Decode(nonce),
        mac: mac,
      ),
      secretKey: wrappingKey,
    );

    return Uint8List.fromList(clear);
  }

  // ---------------------------------------------------------------------------
  // Device wrapping
  // ---------------------------------------------------------------------------

  /// Wrap secret material to a device's X25519 public key.
  ///
  /// An ephemeral X25519 sender key is generated for every wrap.
  ///
  /// Envelope:
  ///
  /// ephemeral_public_key (32 bytes)
  /// +
  /// ciphertext
  /// +
  /// GCM authentication tag
  ///
  /// Nonce is returned separately.
  Future<WrappedSecret> wrapSecretForRecipient({
    required List<int> secretBytes,
    required SimplePublicKey recipientPublicKey,
  }) async {
    final ephemeralKeyPair =
        await _kem.newKeyPair();

    final ephemeralPublicKey =
        await ephemeralKeyPair.extractPublicKey();

    final sharedSecret =
        await _kem.sharedSecretKey(
      keyPair: ephemeralKeyPair,
      remotePublicKey: recipientPublicKey,
    );

    final wrappingKey =
        await _deriveDeviceWrapKey(
      sharedSecret,
    );

    final nonce = randomBytes(12);

    final box = await _aead.encrypt(
      secretBytes,
      secretKey: wrappingKey,
      nonce: nonce,
    );

    return WrappedSecret(
      ciphertext: base64Encode([
        ...ephemeralPublicKey.bytes,
        ...box.cipherText,
        ...box.mac.bytes,
      ]),
      nonce: base64Encode(nonce),
    );
  }

  /// Unwrap secret material using recipient device private key.
  Future<Uint8List> unwrapSecretForRecipient({
    required String wrapped,
    required String nonce,
    required SimpleKeyPair recipientKeyPair,
  }) async {
    final raw = base64Decode(wrapped);

    if (raw.length < 32 + 16) {
      throw StateError(
        'Invalid device-wrapped secret',
      );
    }

    final senderPublicBytes =
        raw.sublist(0, 32);

    final encrypted =
        raw.sublist(32);

    final cipherText =
        encrypted.sublist(
          0,
          encrypted.length - 16,
        );

    final mac = Mac(
      encrypted.sublist(
        encrypted.length - 16,
      ),
    );

    final senderPublicKey =
        SimplePublicKey(
      senderPublicBytes,
      type: KeyPairType.x25519,
    );

    final sharedSecret =
        await _kem.sharedSecretKey(
      keyPair: recipientKeyPair,
      remotePublicKey: senderPublicKey,
    );

    final wrappingKey =
        await _deriveDeviceWrapKey(
      sharedSecret,
    );

    final clear = await _aead.decrypt(
      SecretBox(
        cipherText,
        nonce: base64Decode(nonce),
        mac: mac,
      ),
      secretKey: wrappingKey,
    );

    return Uint8List.fromList(clear);
  }

  Future<SecretKey> _deriveDeviceWrapKey(
    SecretKey shared,
  ) async {
    final hkdf = Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    );

    return hkdf.deriveKey(
      secretKey: shared,

      // Public domain-separation value.
      nonce: utf8.encode(
        'tijori-device-wrap-v1',
      ),

      info: utf8.encode(
        'tijori-urk-device-wrap-v1',
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Record / field encryption
  // ---------------------------------------------------------------------------

  /// Encrypt one sensitive field using a fresh random AES-256 DEK.
  Future<EncryptedField> encryptField({
    required String fieldKey,
    required String plaintext,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final sealed = await encryptBytes(
      data: utf8.encode(plaintext),
      recipientPublicKey: recipientPublicKey,
      senderKeyPair: senderKeyPair,
    );
    return EncryptedField(
      fieldKey: fieldKey,
      ciphertext: sealed.ciphertext,
      nonce: sealed.nonce,
      wrappedDek: sealed.wrappedDek,
      keyVersion: 1,
    );
  }

  /// Decrypt one encrypted record field.
  Future<String> decryptField({
    required EncryptedField field,
    required SimpleKeyPair recipientKeyPair,
    required SimplePublicKey senderPublicKey,
  }) async {
    final clear = await decryptBytes(
      sealed: SealedBytes(
        ciphertext: field.ciphertext,
        nonce: field.nonce,
        wrappedDek: field.wrappedDek,
      ),
      recipientKeyPair: recipientKeyPair,
    );
    return utf8.decode(clear);
  }

  /// Encrypt arbitrary bytes (e.g. an attachment) with a fresh AES-256 DEK,
  /// wrapped to [recipientPublicKey]. Same envelope as record fields.
  Future<SealedBytes> encryptBytes({
    required List<int> data,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final dek = await _aead.newSecretKey();
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(data, secretKey: dek, nonce: nonce);
    final wrapped = await _wrapDek(
      dek: dek,
      recipientPublicKey: recipientPublicKey,
      senderKeyPair: senderKeyPair,
    );
    return SealedBytes(
      ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64Encode(nonce),
      wrappedDek: wrapped,
    );
  }

  Future<Uint8List> decryptBytes({
    required SealedBytes sealed,
    required SimpleKeyPair recipientKeyPair,
  }) async {
    final dek = await _unwrapDek(
      wrapped: sealed.wrappedDek,
      recipientKeyPair: recipientKeyPair,
      senderPublicKey: await recipientKeyPair.extractPublicKey(),
    );
    final raw = base64Decode(sealed.ciphertext);
    if (raw.length < 16) {
      throw StateError('Invalid encrypted data');
    }
    final clear = await _aead.decrypt(
      SecretBox(
        raw.sublist(0, raw.length - 16),
        nonce: base64Decode(sealed.nonce),
        mac: Mac(raw.sublist(raw.length - 16)),
      ),
      secretKey: dek,
    );
    return Uint8List.fromList(clear);
  }

  /// Sharing: unwrap a field's DEK with this account's key and wrap the same
  /// DEK to [recipientPublicKey]. The value itself is not re-encrypted, and
  /// the DEK never leaves this device unwrapped.
  Future<String> rewrapDekForRecipient({
    required String wrappedDek,
    required SimpleKeyPair ownKeyPair,
    required SimplePublicKey recipientPublicKey,
  }) async {
    final dek = await _unwrapDek(
      wrapped: wrappedDek,
      recipientKeyPair: ownKeyPair,
      senderPublicKey: await ownKeyPair.extractPublicKey(),
    );
    return _wrapDek(
      dek: dek,
      recipientPublicKey: recipientPublicKey,
      senderKeyPair: ownKeyPair,
    );
  }

  /// Existing record DEK envelope.
  ///
  /// This intentionally preserves the existing V1 derivation so existing
  /// encrypted records remain decryptable.
  Future<String> _wrapDek({
    required SecretKey dek,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final shared =
        await _kem.sharedSecretKey(
      keyPair: senderKeyPair,
      remotePublicKey:
          recipientPublicKey,
    );

    final kek =
        await _deriveLegacyDekWrapKey(
      shared,
    );

    final nonce =
        randomBytes(12);

    final dekBytes =
        await dek.extractBytes();

    final box =
        await _aead.encrypt(
      dekBytes,
      secretKey: kek,
      nonce: nonce,
    );

    final senderPub =
        await senderKeyPair
            .extractPublicKey();

    return base64Encode([
      ...senderPub.bytes,
      ...nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
  }

  Future<SecretKey> _unwrapDek({
    required String wrapped,
    required SimpleKeyPair recipientKeyPair,
    required SimplePublicKey senderPublicKey,
  }) async {
    final raw =
        base64Decode(wrapped);

    if (raw.length < 60) {
      throw StateError(
        'Invalid wrapped DEK',
      );
    }

    // Embedded sender public key.
    final embeddedSenderBytes =
        raw.sublist(0, 32);

    final embeddedSender =
        SimplePublicKey(
      embeddedSenderBytes,
      type: KeyPairType.x25519,
    );

    // Prefer the embedded sender key because the envelope is self-contained.
    //
    // [senderPublicKey] is retained in the API for backwards compatibility.
    final shared =
        await _kem.sharedSecretKey(
      keyPair:
          recipientKeyPair,
      remotePublicKey:
          embeddedSender,
    );

    final kek =
        await _deriveLegacyDekWrapKey(
      shared,
    );

    final nonce =
        raw.sublist(
      32,
      44,
    );

    final mac =
        Mac(
      raw.sublist(
        raw.length - 16,
      ),
    );

    final cipherText =
        raw.sublist(
      44,
      raw.length - 16,
    );

    final dekBytes =
        await _aead.decrypt(
      SecretBox(
        cipherText,
        nonce: nonce,
        mac: mac,
      ),
      secretKey: kek,
    );

    return SecretKey(
      dekBytes,
    );
  }

  /// IMPORTANT:
  ///
  /// Preserve this derivation for old record compatibility.
  Future<SecretKey> _deriveLegacyDekWrapKey(
    SecretKey shared,
  ) async {
    final hkdf = Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    );

    return hkdf.deriveKey(
      secretKey: shared,
      info: utf8.encode(
        'tijori-dek-wrap-v1',
      ),
      nonce: utf8.encode(
        'tijori',
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Legacy V1 helpers
  // ---------------------------------------------------------------------------

  /// Legacy password-derived KEK.
  ///
  /// DO NOT use for V2 account setup.
  /// Kept only for migration of old accounts.
  Future<SecretKey> deriveLegacyPasswordKek(
    String passphrase,
    Uint8List salt,
  ) async {
    final kdf = Argon2id(
      parallelism: 1,
      memory: 12000,
      iterations: 3,
      hashLength: 32,
    );

    return kdf.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
  }
}


/// AES-GCM encrypted secret.
class WrappedSecret {
  WrappedSecret({
    required this.ciphertext,
    required this.nonce,
  });

  final String ciphertext;
  final String nonce;
}


/// Server-storable encrypted field.
/// One AES-256-GCM envelope: ciphertext‖tag, nonce and wrapped DEK (base64).
class SealedBytes {
  const SealedBytes({
    required this.ciphertext,
    required this.nonce,
    required this.wrappedDek,
  });

  final String ciphertext;
  final String nonce;
  final String wrappedDek;

  Map<String, dynamic> toJson() => {
        'ciphertext': ciphertext,
        'nonce': nonce,
        'wrapped_dek': wrappedDek,
      };

  factory SealedBytes.fromJson(Map<String, dynamic> json) => SealedBytes(
        ciphertext: json['ciphertext'] as String,
        nonce: json['nonce'] as String,
        wrappedDek: json['wrapped_dek'] as String,
      );
}

class EncryptedField {
  EncryptedField({
    required this.fieldKey,
    required this.ciphertext,
    required this.nonce,
    required this.wrappedDek,
    required this.keyVersion,
  });

  final String fieldKey;
  final String ciphertext;
  final String nonce;
  final String wrappedDek;
  final int keyVersion;

  Map<String, dynamic> toJson() => {
        'field_key': fieldKey,
        'ciphertext': ciphertext,
        'nonce': nonce,
        'wrapped_dek': wrappedDek,
        'key_version': keyVersion,
      };

  factory EncryptedField.fromJson(
    Map<String, dynamic> json,
  ) {
    return EncryptedField(
      fieldKey:
          json['field_key'] as String,
      ciphertext:
          json['ciphertext'] as String,
      nonce:
          json['nonce'] as String,
      wrappedDek:
          (json['wrapped_dek'] ?? '')
              as String,
      keyVersion:
          (json['key_version'] ?? 1)
              as int,
    );
  }
}