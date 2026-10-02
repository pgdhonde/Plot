import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// On-device zero-knowledge cryptography (requirements R1, R2, R15).
///
/// Keys are generated on the device. Sensitive data is encrypted locally with
/// AES-256-GCM using a unique random per-object DEK and a unique 96-bit nonce.
/// DEKs are wrapped (envelope-encrypted) to a recipient public key. The server
/// only ever receives ciphertext, nonces and wrapped DEKs — never plaintext
/// keys or DEKs.
class CryptoService {
  final _aead = AesGcm.with256bits();
  final _kem = X25519();
  final _rng = Random.secure();

  /// Generate the device recipient key pair (X25519 for ECDH envelope wrap).
  Future<SimpleKeyPair> generateKeyPair() => _kem.newKeyPair();

  Uint8List randomBytes(int n) =>
      Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

  /// Derive a KEK from the user's passphrase (memory-hard KDF).
  Future<SecretKey> deriveKek(String passphrase, Uint8List salt) async {
    final kdf = Argon2id(
      parallelism: 1,
      memory: 12000,
      iterations: 3,
      hashLength: 32,
    );
    return kdf.deriveKeyFromPassword(password: passphrase, nonce: salt);
  }

  /// Wrap (encrypt) a device private key with the KEK for server-side storage.
  /// The server stores this opaque blob and cannot open it.
  Future<String> wrapPrivateKey(SecretKey kek, List<int> privateKeyBytes) async {
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(privateKeyBytes,
        secretKey: kek, nonce: nonce);
    return base64Encode([...nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  /// Encrypt a plaintext field with a fresh per-object DEK, then wrap the DEK
  /// to [recipientPublicKey]. Returns the parts the server will store.
  Future<EncryptedField> encryptField({
    required String fieldKey,
    required String plaintext,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final dek = await _aead.newSecretKey();
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(utf8.encode(plaintext),
        secretKey: dek, nonce: nonce);
    final wrapped = await _wrapDek(
      dek: dek,
      recipientPublicKey: recipientPublicKey,
      senderKeyPair: senderKeyPair,
    );
    return EncryptedField(
      fieldKey: fieldKey,
      ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64Encode(nonce),
      wrappedDek: wrapped,
      keyVersion: 1,
    );
  }

  /// Decrypt a field fetched from the server using the device private key.
  Future<String> decryptField({
    required EncryptedField field,
    required SimpleKeyPair recipientKeyPair,
    required SimplePublicKey senderPublicKey,
  }) async {
    final dek = await _unwrapDek(
      wrapped: field.wrappedDek,
      recipientKeyPair: recipientKeyPair,
      senderPublicKey: senderPublicKey,
    );
    final raw = base64Decode(field.ciphertext);
    final mac = Mac(raw.sublist(raw.length - 16));
    final cipherText = raw.sublist(0, raw.length - 16);
    final clear = await _aead.decrypt(
      SecretBox(cipherText, nonce: base64Decode(field.nonce), mac: mac),
      secretKey: dek,
    );
    return utf8.decode(clear);
  }

  /// Envelope-wrap a DEK: ECDH(sender, recipient) -> HKDF -> AES-GCM(DEK).
  Future<String> _wrapDek({
    required SecretKey dek,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final shared = await _kem.sharedSecretKey(
      keyPair: senderKeyPair,
      remotePublicKey: recipientPublicKey,
    );
    final kek = await _deriveWrapKey(shared);
    final nonce = randomBytes(12);
    final dekBytes = await dek.extractBytes();
    final box = await _aead.encrypt(dekBytes, secretKey: kek, nonce: nonce);
    final senderPub = await senderKeyPair.extractPublicKey();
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
    final raw = base64Decode(wrapped);
    // Skip embedded sender public key (32 bytes for X25519).
    final nonce = raw.sublist(32, 44);
    final mac = Mac(raw.sublist(raw.length - 16));
    final cipherText = raw.sublist(44, raw.length - 16);
    final shared = await _kem.sharedSecretKey(
      keyPair: recipientKeyPair,
      remotePublicKey: senderPublicKey,
    );
    final kek = await _deriveWrapKey(shared);
    final dekBytes = await _aead.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: mac),
      secretKey: kek,
    );
    return SecretKey(dekBytes);
  }

  Future<SecretKey> _deriveWrapKey(SecretKey shared) async {
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    return hkdf.deriveKey(
      secretKey: shared,
      info: utf8.encode('tijori-dek-wrap-v1'),
      nonce: utf8.encode('tijori'),
    );
  }
}

/// The server-storable parts of an encrypted field.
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

  factory EncryptedField.fromJson(Map<String, dynamic> json) => EncryptedField(
        fieldKey: json['field_key'] as String,
        ciphertext: json['ciphertext'] as String,
        nonce: json['nonce'] as String,
        wrappedDek: (json['wrapped_dek'] ?? '') as String,
        keyVersion: (json['key_version'] ?? 1) as int,
      );
}
