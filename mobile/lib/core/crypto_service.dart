import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'stream_cipher.dart';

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
      final end = (i + 8 < encoded.length) ? i + 8 : encoded.length;

      parts.add(encoded.substring(i, end));
    }

    return parts.join('-');
  }

  /// Convert printable recovery key back into SecretKey.
  SecretKey recoveryKeyFromString(String value) {
    var cleaned = value.replaceAll('-', '').replaceAll(' ', '').trim();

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

    final cipherText = raw.sublist(0, raw.length - 16);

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
    final ephemeralKeyPair = await _kem.newKeyPair();

    final ephemeralPublicKey = await ephemeralKeyPair.extractPublicKey();

    final sharedSecret = await _kem.sharedSecretKey(
      keyPair: ephemeralKeyPair,
      remotePublicKey: recipientPublicKey,
    );

    final wrappingKey = await _deriveDeviceWrapKey(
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

    final senderPublicBytes = raw.sublist(0, 32);

    final encrypted = raw.sublist(32);

    final cipherText = encrypted.sublist(
      0,
      encrypted.length - 16,
    );

    final mac = Mac(
      encrypted.sublist(
        encrypted.length - 16,
      ),
    );

    final senderPublicKey = SimplePublicKey(
      senderPublicBytes,
      type: KeyPairType.x25519,
    );

    final sharedSecret = await _kem.sharedSecretKey(
      keyPair: recipientKeyPair,
      remotePublicKey: senderPublicKey,
    );

    final wrappingKey = await _deriveDeviceWrapKey(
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
  // Record / field encryption — envelope v2 (ADR-005 F2)
  // ---------------------------------------------------------------------------
  //
  // Every value gets a fresh AES-256 DEK, wrapped to each reader. v2 binds
  // the value to where it belongs ([SealContext], e.g. record + field) and
  // to who wrote it and for whom:
  //
  //   wrapped DEK  0x02 | sender pub (32) | nonce (12) | DEK ct (32) | tag (16)
  //                KEK = HKDF-SHA256(X25519(sender, recipient),
  //                                  salt "tijori", info "tijori-dek-wrap-v2")
  //                AAD "tijori-v2|wrap|<context>|from:<sender>|to:<recipient>"
  //                (keys as standard base64)
  //   content      AES-256-GCM(data, DEK), AAD "tijori-v2|data|<context>"
  //
  // Opening checks that the embedded sender is one of the keys expected for
  // that value (v1 too) and, for v2, that the value sits where it was put.
  // v1 (a 92-byte wrap: no version byte, no context) still opens, so older
  // data stays readable; it becomes v2 when next edited.

  static const _wrapV1Length = 32 + 12 + 32 + 16;
  static const _wrapV2 = 2;

  /// Encrypt one sensitive record field using a fresh random AES-256 DEK.
  Future<EncryptedField> encryptField({
    required String recordId,
    required String fieldKey,
    required String plaintext,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final sealed = await encryptBytes(
      data: utf8.encode(plaintext),
      context: SealContext.field(recordId, fieldKey),
      recipientPublicKey: recipientPublicKey,
      senderKeyPair: senderKeyPair,
    );
    return EncryptedField(
      fieldKey: fieldKey,
      ciphertext: sealed.ciphertext,
      nonce: sealed.nonce,
      wrappedDek: sealed.wrappedDek,
      keyVersion: _wrapV2,
    );
  }

  /// Decrypt one record field. [senders] are the keys allowed to have
  /// written it (the record owner's).
  Future<String> decryptField({
    required String recordId,
    required EncryptedField field,
    required SimpleKeyPair recipientKeyPair,
    required List<SimplePublicKey> senders,
  }) async {
    final clear = await decryptBytes(
      sealed: SealedBytes(
        ciphertext: field.ciphertext,
        nonce: field.nonce,
        wrappedDek: field.wrappedDek,
      ),
      context: SealContext.field(recordId, field.fieldKey),
      recipientKeyPair: recipientKeyPair,
      senders: senders,
    );
    return utf8.decode(clear);
  }

  /// Encrypt arbitrary bytes (an attachment, a task…) with a fresh AES-256
  /// DEK, bound to [context] and wrapped to [recipientPublicKey].
  Future<SealedBytes> encryptBytes({
    required List<int> data,
    required String context,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final dek = await _aead.newSecretKey();
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(
      data,
      secretKey: dek,
      nonce: nonce,
      aad: _dataAad(context),
    );
    final wrapped = await _wrapDek(
      dek: dek,
      context: context,
      recipientPublicKey: recipientPublicKey,
      senderKeyPair: senderKeyPair,
    );
    return SealedBytes(
      ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64Encode(nonce),
      wrappedDek: wrapped,
    );
  }

  /// Like [encryptBytes], but for several readers (ADR-017 slice 4: each
  /// staff member of a firm behind a portal): the data is encrypted once
  /// with one fresh DEK, and that DEK is wrapped (v2) separately to each of
  /// [recipients] (key id → public key). Each wrap names its own reader in
  /// its AAD, so a wrap can't be passed off as another reader's.
  Future<SealedForMany> encryptBytesToMany({
    required List<int> data,
    required String context,
    required Map<String, SimplePublicKey> recipients,
    required SimpleKeyPair senderKeyPair,
  }) async {
    if (recipients.isEmpty) {
      throw ArgumentError('At least one reader is needed.');
    }
    final dek = await _aead.newSecretKey();
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(
      data,
      secretKey: dek,
      nonce: nonce,
      aad: _dataAad(context),
    );
    final ids = recipients.keys.toList()..sort();
    return SealedForMany(
      ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64Encode(nonce),
      wraps: {
        for (final id in ids)
          id: await _wrapDek(
            dek: dek,
            context: context,
            recipientPublicKey: recipients[id]!,
            senderKeyPair: senderKeyPair,
          ),
      },
    );
  }

  /// Opens a value sealed by [encryptBytes]. Throws if it was written by a
  /// key not in [senders], or (v2) if it doesn't belong at [context].
  Future<Uint8List> decryptBytes({
    required SealedBytes sealed,
    required String context,
    required SimpleKeyPair recipientKeyPair,
    required List<SimplePublicKey> senders,
  }) async {
    final (dek, version) = await _unwrapDek(
      wrapped: sealed.wrappedDek,
      context: context,
      recipientKeyPair: recipientKeyPair,
      senders: senders,
    );
    return _openData(sealed, dek, version == _wrapV2 ? _dataAad(context) : null);
  }

  /// A value a vendor delivered to the inbox. Vendors have no registered key,
  /// so the sender can't be checked: the app shows it as unverified and, on
  /// accept, re-seals it as the user's own v2 value.
  ///
  /// v1 (no context) and v2 (ADR-017: bound to [context], e.g.
  /// [SealContext.deliveryField]) both open. A v2 value only opens at the
  /// place it was sealed for, so the server can't move a value from one
  /// delivery or file to another.
  Future<Uint8List> openUnverifiedDelivery({
    required SealedBytes sealed,
    required SimpleKeyPair recipientKeyPair,
    String? context,
  }) async {
    final raw = base64Decode(sealed.wrappedDek);
    if (raw.length == _wrapV1Length) {
      final dek = await _openWrapV1(raw, recipientKeyPair);
      return _openData(sealed, dek, null);
    }
    if (raw.length == _wrapV1Length + 1 && raw[0] == _wrapV2 && context != null) {
      // The partner's one-time key is the sender: any sender is accepted
      // (unverified), but it is still bound into the wrap.
      final (dek, _) = await _unwrapDek(
        wrapped: sealed.wrappedDek,
        context: context,
        recipientKeyPair: recipientKeyPair,
        senders: [
          SimplePublicKey(raw.sublist(1, 33), type: KeyPairType.x25519),
        ],
      );
      return _openData(sealed, dek, _dataAad(context));
    }
    throw const EnvelopeException('Unsupported delivery format');
  }

  /// Opens the key of a file a partner delivered in chunks (ADR-023
  /// Addendum B). As for [openUnverifiedDelivery], the partner's one-time
  /// key is the sender and any sender is accepted (unverified), but it is
  /// still bound into the wrap together with [context]. Only v2 wraps.
  Future<StreamOpener> openUnverifiedDeliveryStream({
    required String wrappedDek,
    required List<int> header,
    required String context,
    required SimpleKeyPair recipientKeyPair,
  }) async {
    final raw = base64Decode(wrappedDek);
    if (raw.length != _wrapV1Length + 1 || raw[0] != _wrapV2) {
      throw const EnvelopeException('Stream files need envelope v2');
    }
    return openStreamFile(
      wrappedDek: wrappedDek,
      header: header,
      context: context,
      recipientKeyPair: recipientKeyPair,
      senders: [SimplePublicKey(raw.sublist(1, 33), type: KeyPairType.x25519)],
    );
  }

  /// Sharing: unwrap a value's DEK with this account's key and wrap the same
  /// DEK to [recipientPublicKey], keeping the value's envelope version (its
  /// content is not re-encrypted). The DEK never leaves this device
  /// unwrapped.
  Future<String> rewrapDekForRecipient({
    required String wrappedDek,
    required String context,
    required SimpleKeyPair ownKeyPair,
    required SimplePublicKey recipientPublicKey,
  }) async {
    final own = await ownKeyPair.extractPublicKey();
    final (dek, version) = await _unwrapDek(
      wrapped: wrappedDek,
      context: context,
      recipientKeyPair: ownKeyPair,
      senders: [own],
    );
    return version == _wrapV2
        ? _wrapDek(
            dek: dek,
            context: context,
            recipientPublicKey: recipientPublicKey,
            senderKeyPair: ownKeyPair,
          )
        : _wrapDekV1(
            dek: dek,
            recipientPublicKey: recipientPublicKey,
            senderKeyPair: ownKeyPair,
          );
  }

  /// Starts a "Tijori stream v1" file (ADR-023): a fresh DEK, fresh salt and
  /// prefix, and the DEK wrapped (v2) to [recipientPublicKey] exactly as
  /// [encryptBytes] wraps it, so sharing works unchanged.
  Future<({StreamSealer sealer, String wrappedDek})> startStreamFile({
    required String context,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final dek = await _aead.newSecretKey();
    final sealer = await StreamSealer.create(
      dek: dek,
      context: context,
      salt: randomBytes(32),
      prefix: randomBytes(7),
    );
    final wrapped = await _wrapDek(
      dek: dek,
      context: context,
      recipientPublicKey: recipientPublicKey,
      senderKeyPair: senderKeyPair,
    );
    return (sealer: sealer, wrappedDek: wrapped);
  }

  /// Like [startStreamFile], for several readers (a firm behind a portal,
  /// ADR-023 Addendum A2): one fresh DEK, wrapped (v2) separately to each of
  /// [recipients] (key id → public key), exactly as [encryptBytesToMany]
  /// wraps it.
  Future<({StreamSealer sealer, Map<String, String> wraps})>
      startStreamFileToMany({
    required String context,
    required Map<String, SimplePublicKey> recipients,
    required SimpleKeyPair senderKeyPair,
  }) async {
    if (recipients.isEmpty) {
      throw ArgumentError('At least one reader is needed.');
    }
    final dek = await _aead.newSecretKey();
    final sealer = await StreamSealer.create(
      dek: dek,
      context: context,
      salt: randomBytes(32),
      prefix: randomBytes(7),
    );
    final ids = recipients.keys.toList()..sort();
    return (
      sealer: sealer,
      wraps: {
        for (final id in ids)
          id: await _wrapDek(
            dek: dek,
            context: context,
            recipientPublicKey: recipients[id]!,
            senderKeyPair: senderKeyPair,
          ),
      },
    );
  }

  /// Opens a stream file's key. Only v2 wraps are accepted for stream files.
  Future<StreamOpener> openStreamFile({
    required String wrappedDek,
    required List<int> header,
    required String context,
    required SimpleKeyPair recipientKeyPair,
    required List<SimplePublicKey> senders,
  }) async {
    final (dek, version) = await _unwrapDek(
      wrapped: wrappedDek,
      context: context,
      recipientKeyPair: recipientKeyPair,
      senders: senders,
    );
    if (version != _wrapV2) {
      throw const EnvelopeException('Stream files need envelope v2');
    }
    return StreamOpener.create(dek: dek, context: context, header: header);
  }

  List<int> _dataAad(String context) =>
      utf8.encode('tijori-v2|data|$context');

  List<int> _wrapAad(
          String context, List<int> senderPub, List<int> recipientPub) =>
      utf8.encode('tijori-v2|wrap|$context'
          '|from:${base64Encode(senderPub)}|to:${base64Encode(recipientPub)}');

  Future<Uint8List> _openData(
      SealedBytes sealed, SecretKey dek, List<int>? aad) async {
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
      aad: aad ?? const <int>[],
    );
    return Uint8List.fromList(clear);
  }

  /// v2 DEK envelope (see the section comment).
  Future<String> _wrapDek({
    required SecretKey dek,
    required String context,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final shared = await _kem.sharedSecretKey(
      keyPair: senderKeyPair,
      remotePublicKey: recipientPublicKey,
    );
    final kek = await _deriveDekWrapKey(shared, 'tijori-dek-wrap-v2');
    final senderPub = await senderKeyPair.extractPublicKey();
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(
      await dek.extractBytes(),
      secretKey: kek,
      nonce: nonce,
      aad: _wrapAad(context, senderPub.bytes, recipientPublicKey.bytes),
    );
    return base64Encode([
      _wrapV2,
      ...senderPub.bytes,
      ...nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
  }

  /// v1 DEK envelope, kept only so shared copies of v1 values stay v1.
  Future<String> _wrapDekV1({
    required SecretKey dek,
    required SimplePublicKey recipientPublicKey,
    required SimpleKeyPair senderKeyPair,
  }) async {
    final shared = await _kem.sharedSecretKey(
      keyPair: senderKeyPair,
      remotePublicKey: recipientPublicKey,
    );
    final kek = await _deriveDekWrapKey(shared, 'tijori-dek-wrap-v1');
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(
      await dek.extractBytes(),
      secretKey: kek,
      nonce: nonce,
    );
    final senderPub = await senderKeyPair.extractPublicKey();
    return base64Encode([
      ...senderPub.bytes,
      ...nonce,
      ...box.cipherText,
      ...box.mac.bytes,
    ]);
  }

  /// Opens a wrapped DEK (v1 or v2) and returns it with its version. The
  /// embedded sender must be one of [senders].
  Future<(SecretKey, int)> _unwrapDek({
    required String wrapped,
    required String context,
    required SimpleKeyPair recipientKeyPair,
    required List<SimplePublicKey> senders,
  }) async {
    final raw = base64Decode(wrapped);
    final int version;
    final Uint8List body;
    if (raw.length == _wrapV1Length) {
      version = 1;
      body = raw;
    } else if (raw.length == _wrapV1Length + 1 && raw[0] == _wrapV2) {
      version = _wrapV2;
      body = raw.sublist(1);
    } else {
      throw const EnvelopeException('Unknown envelope format');
    }

    final senderBytes = body.sublist(0, 32);
    if (!senders.any((k) => _sameBytes(k.bytes, senderBytes))) {
      throw const EnvelopeException('Written by an unexpected key');
    }
    if (version == 1) {
      return (await _openWrapV1(body, recipientKeyPair), 1);
    }

    final shared = await _kem.sharedSecretKey(
      keyPair: recipientKeyPair,
      remotePublicKey: SimplePublicKey(senderBytes, type: KeyPairType.x25519),
    );
    final kek = await _deriveDekWrapKey(shared, 'tijori-dek-wrap-v2');
    final recipientPub = await recipientKeyPair.extractPublicKey();
    final dekBytes = await _aead.decrypt(
      SecretBox(
        body.sublist(44, body.length - 16),
        nonce: body.sublist(32, 44),
        mac: Mac(body.sublist(body.length - 16)),
      ),
      secretKey: kek,
      aad: _wrapAad(context, senderBytes, recipientPub.bytes),
    );
    return (SecretKey(dekBytes), _wrapV2);
  }

  /// v1: sender (32) | nonce (12) | DEK ct (32) | tag (16), no AAD.
  Future<SecretKey> _openWrapV1(
      List<int> raw, SimpleKeyPair recipientKeyPair) async {
    final shared = await _kem.sharedSecretKey(
      keyPair: recipientKeyPair,
      remotePublicKey:
          SimplePublicKey(raw.sublist(0, 32), type: KeyPairType.x25519),
    );
    final kek = await _deriveDekWrapKey(shared, 'tijori-dek-wrap-v1');
    final dekBytes = await _aead.decrypt(
      SecretBox(
        raw.sublist(44, raw.length - 16),
        nonce: raw.sublist(32, 44),
        mac: Mac(raw.sublist(raw.length - 16)),
      ),
      secretKey: kek,
    );
    return SecretKey(dekBytes);
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// IMPORTANT: v1 ("tijori-dek-wrap-v1") must stay exactly as it is, or
  /// existing records stop opening.
  Future<SecretKey> _deriveDekWrapKey(SecretKey shared, String info) {
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      info: utf8.encode(info),
      nonce: utf8.encode('tijori'),
    );
  }

  // ---------------------------------------------------------------------------
  // Account signing key and the signed device list (ADR-007 Part 2)
  // ---------------------------------------------------------------------------
  //
  //   key        Ed25519, made on a device. Its 32-byte seed is locked with
  //              the root key: AES-256-GCM, associated data
  //              "tijori-v2|signing-key|user:<user>". Only a holder of the
  //              root key could have locked it, so a device that opens it
  //              knows the server didn't swap it.
  //   signature  Ed25519 over "tijori-device-list-v1\n" + payload (UTF-8)
  //   payload    {"v":1,"user":"<user>","version":<n>,
  //               "devices":[{"id":"<id>","key":"<base64>"}, ...]}
  //              devices sorted by id, built by [deviceListPayload].

  final Ed25519 _signer = Ed25519();

  Future<SimpleKeyPair> generateSigningKeyPair() => _signer.newKeyPair();

  Future<SimpleKeyPair> signingKeyPairFromSeed(List<int> seed) =>
      _signer.newKeyPairFromSeed(seed);

  List<int> _signingKeyAad(String userId) =>
      utf8.encode('tijori-v2|signing-key|user:$userId');

  /// The signing key's seed locked with the root key, for the server to keep.
  Future<WrappedSecret> lockSigningKey({
    required SecretKey rootKey,
    required List<int> seed,
    required String userId,
  }) async {
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(seed,
        secretKey: rootKey, nonce: nonce, aad: _signingKeyAad(userId));
    return WrappedSecret(
      ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64Encode(nonce),
    );
  }

  /// Opens a seed locked by [lockSigningKey]; throws if it was altered or
  /// locked with another root key.
  Future<Uint8List> unlockSigningKey({
    required SecretKey rootKey,
    required String ciphertext,
    required String nonce,
    required String userId,
  }) async {
    final raw = base64Decode(ciphertext);
    if (raw.length < 16) throw const EnvelopeException('Invalid signing key');
    final clear = await _aead.decrypt(
      SecretBox(raw.sublist(0, raw.length - 16),
          nonce: base64Decode(nonce), mac: Mac(raw.sublist(raw.length - 16))),
      secretKey: rootKey,
      aad: _signingKeyAad(userId),
    );
    return Uint8List.fromList(clear);
  }

  /// The exact text that is signed for a device list.
  static String deviceListPayload({
    required String userId,
    required int version,
    required Map<String, String> devices,
  }) {
    final ids = devices.keys.toList()..sort();
    return jsonEncode({
      'v': 1,
      'user': userId,
      'version': version,
      'devices': [
        for (final id in ids) {'id': id, 'key': devices[id]},
      ],
    });
  }

  List<int> _deviceListMessage(String payload) =>
      utf8.encode('tijori-device-list-v1\n$payload');

  Future<String> signDeviceList(String payload, SimpleKeyPair signingKey) async {
    final sig = await _signer.sign(_deviceListMessage(payload),
        keyPair: signingKey);
    return base64Encode(sig.bytes);
  }

  Future<bool> verifyDeviceList({
    required String payload,
    required String signature,
    required SimplePublicKey signingPublicKey,
  }) async {
    try {
      return await _signer.verify(
        _deviceListMessage(payload),
        signature: Signature(base64Decode(signature),
            publicKey: signingPublicKey),
      );
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // Linking a device (ADR-007 Part 3)
  // ---------------------------------------------------------------------------
  //
  // Both devices show this 6-digit number and the user checks they match:
  //   SHA-256("tijori-link-code-v1|<session>|<new device key>|<signing key>")
  //   first 4 bytes, big-endian, mod 1 000 000, as 6 digits.
  // The new device uses its own key and the signing key the server gave it;
  // the trusted device uses the key from the QR code (or the server, for a
  // typed code) and its own verified signing key. A swapped key on either
  // side gives a different number.

  static Future<String> linkCode({
    required String sessionId,
    required String devicePublicKey,
    required String signingPublicKey,
  }) async {
    final hash = await Sha256().hash(utf8.encode(
        'tijori-link-code-v1|$sessionId|$devicePublicKey|$signingPublicKey'));
    final b = hash.bytes;
    final n = ((b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]) % 1000000;
    return n.toString().padLeft(6, '0');
  }

  // ---------------------------------------------------------------------------
  // Confirming a family member (ADR-007 Part 4)
  // ---------------------------------------------------------------------------
  //
  // On a call, both phones show 4 pictures read aloud:
  //   SHA-256("tijori-confirm-v1|<lower key>|<higher key>") — the two
  //   account keys (base64) in sorted order, so both phones get the same
  //   bytes — then 4 × 6 bits from the first 3 bytes, each an index into
  //   the 64 pictures (24 bits, compared live).

  static Future<List<int>> confirmPictureIndexes(
      String keyA, String keyB) async {
    final pair = [keyA, keyB]..sort();
    final b = (await Sha256().hash(
            utf8.encode('tijori-confirm-v1|${pair[0]}|${pair[1]}')))
        .bytes;
    final bits = (b[0] << 16) | (b[1] << 8) | b[2];
    return [for (var i = 3; i >= 0; i--) (bits >> (6 * i)) & 0x3f];
  }

  // ---------------------------------------------------------------------------
  // Backup codes (ADR-006)
  // ---------------------------------------------------------------------------
  //
  // Each code is 20 Crockford base32 characters (100 bits), shown in groups
  // of 4 joined by "-". The dash is never part of a code, unlike the old
  // recovery key (ADR-006 §7).
  //
  //   key     HKDF-SHA256(code, salt "tijori-backup:<user>",
  //                       info "tijori-backup-code-v1"), 32 bytes
  //   lookup  same, info "tijori-backup-code-id-v1", 16 bytes, hex
  //   copy    AES-256-GCM(root key), associated data
  //           "tijori-v2|backup-code|user:<user>"
  //
  // A 100-bit random code needs no slow key stretching.

  static const backupCodeAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const backupCodeLength = 20;

  /// A new random backup code, e.g. "K7QF-2M9D-XR4T-8BHW-3NPA".
  String generateBackupCode() {
    // 256 is a multiple of 32, so `byte % 32` is uniform.
    final chars = [
      for (final b in randomBytes(backupCodeLength))
        backupCodeAlphabet[b % backupCodeAlphabet.length],
    ].join();
    return [
      for (var i = 0; i < backupCodeLength; i += 4) chars.substring(i, i + 4),
    ].join('-');
  }

  /// The code as typed → its canonical form, or null if it can't be one.
  /// Accepts lower case, spaces or dashes anywhere, and I/L → 1, O → 0.
  static String? normalizeBackupCode(String typed) {
    final c = typed
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-]'), '')
        .replaceAll('I', '1')
        .replaceAll('L', '1')
        .replaceAll('O', '0');
    if (c.length != backupCodeLength) return null;
    for (final ch in c.split('')) {
      if (!backupCodeAlphabet.contains(ch)) return null;
    }
    return c;
  }

  Future<List<int>> _backupCodeHkdf(
    String code,
    String userId,
    String info,
    int length,
  ) async {
    final normalized = normalizeBackupCode(code);
    if (normalized == null) {
      throw const FormatException('Not a backup code');
    }
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: length).deriveKey(
      secretKey: SecretKey(utf8.encode(normalized)),
      nonce: utf8.encode('tijori-backup:$userId'),
      info: utf8.encode(info),
    );
    return key.extractBytes();
  }

  /// The one-way ID the server files this code's copy under.
  Future<String> backupCodeLookupId(String code, String userId) async {
    final bytes =
        await _backupCodeHkdf(code, userId, 'tijori-backup-code-id-v1', 16);
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  List<int> _backupCodeAad(String userId) =>
      utf8.encode('tijori-v2|backup-code|user:$userId');

  /// The root key locked with [code], for the server to keep.
  Future<WrappedSecret> lockRootKeyWithBackupCode({
    required String code,
    required String userId,
    required List<int> rootKey,
  }) async {
    final key = SecretKey(
        await _backupCodeHkdf(code, userId, 'tijori-backup-code-v1', 32));
    final nonce = randomBytes(12);
    final box = await _aead.encrypt(
      rootKey,
      secretKey: key,
      nonce: nonce,
      aad: _backupCodeAad(userId),
    );
    return WrappedSecret(
      ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64Encode(nonce),
    );
  }

  /// Opens a copy made by [lockRootKeyWithBackupCode]. Throws if the code is
  /// wrong or the copy was altered.
  Future<Uint8List> unlockRootKeyWithBackupCode({
    required String code,
    required String userId,
    required String ciphertext,
    required String nonce,
  }) async {
    final key = SecretKey(
        await _backupCodeHkdf(code, userId, 'tijori-backup-code-v1', 32));
    final raw = base64Decode(ciphertext);
    if (raw.length < 16) throw StateError('Invalid backup-code copy');
    final clear = await _aead.decrypt(
      SecretBox(
        raw.sublist(0, raw.length - 16),
        nonce: base64Decode(nonce),
        mac: Mac(raw.sublist(raw.length - 16)),
      ),
      secretKey: key,
      aad: _backupCodeAad(userId),
    );
    return Uint8List.fromList(clear);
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

/// One value encrypted once and its DEK wrapped to several readers
/// ([CryptoService.encryptBytesToMany]).
class SealedForMany {
  const SealedForMany({
    required this.ciphertext,
    required this.nonce,
    required this.wraps,
  });

  final String ciphertext;
  final String nonce;

  /// Reader key id → wrapped DEK (base64, envelope v2).
  final Map<String, String> wraps;

  /// The copy one reader opens with [CryptoService.decryptBytes].
  SealedBytes forReader(String keyId) => SealedBytes(
      ciphertext: ciphertext, nonce: nonce, wrappedDek: wraps[keyId]!);

  Map<String, dynamic> toJson() => {
        'ciphertext': ciphertext,
        'nonce': nonce,
        'wraps': [
          for (final e in wraps.entries)
            {'key_id': e.key, 'wrapped_dek': e.value},
        ],
      };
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
      fieldKey: json['field_key'] as String,
      ciphertext: json['ciphertext'] as String,
      nonce: json['nonce'] as String,
      wrappedDek: (json['wrapped_dek'] ?? '') as String,
      keyVersion: (json['key_version'] ?? 1) as int,
    );
  }
}

/// The value was not written by an expected key, or doesn't belong where it
/// was found, or isn't a format this app reads (ADR-005 F2).
class EnvelopeException implements Exception {
  const EnvelopeException(this.message);
  final String message;

  @override
  String toString() => 'EnvelopeException: $message';
}

/// Where a value belongs, bound into its encryption (envelope v2). Each part
/// is URI-encoded so a "|" or ":" inside a field name can't fake another
/// place.
abstract final class SealContext {
  static String _e(String s) => Uri.encodeComponent(s);

  static String field(String recordId, String fieldKey) =>
      'rec:${_e(recordId)}|fld:${_e(fieldKey)}';

  /// [part] is "name" or "content".
  static String attachment(String recordId, String attachmentId, String part) =>
      'rec:${_e(recordId)}|att:${_e(attachmentId)}|${_e(part)}';

  /// [part] is "content" or "evidence".
  static String activity(String recordId, String activityId, String part) =>
      'rec:${_e(recordId)}|act:${_e(activityId)}|${_e(part)}';

  static String instruction(String recordId) =>
      'rec:${_e(recordId)}|instruction';

  static String contactDetails(String contactId) =>
      'contact:${_e(contactId)}|details';

  static String flowAuthority(String flowId) =>
      'flow:${_e(flowId)}|authority';

  static String flowStep(String flowId, int step) =>
      'flow:${_e(flowId)}|step:$step';

  /// A field a partner sealed for a delivery (ADR-017).
  static String deliveryField(String deliveryId, String fieldKey) =>
      'dlv:${_e(deliveryId)}|fld:${_e(fieldKey)}';

  /// A file a partner sealed for a delivery; [part] is "name" or "content".
  static String deliveryFile(String deliveryId, String fileId, String part) =>
      'dlv:${_e(deliveryId)}|file:${_e(fileId)}|${_e(part)}';

  /// A field the customer shares with a firm, sealed to the firm's key
  /// (ADR-017 slice 3).
  static String shareField(String shareId, String fieldKey) =>
      'shr:${_e(shareId)}|fld:${_e(fieldKey)}';

  /// A file the customer shares with a firm; [part] is "name" or "content".
  static String shareFile(String shareId, String fileId, String part) =>
      'shr:${_e(shareId)}|file:${_e(fileId)}|${_e(part)}';

  /// The customer's note to the firm with a share.
  static String shareNote(String shareId) => 'shr:${_e(shareId)}|note';

  /// What a firm asked for, sealed by the firm to the customer's key.
  static String requestItemName(String requestId, String itemId) =>
      'req:${_e(requestId)}|item:${_e(itemId)}|name';

  static String requestReason(String requestId) =>
      'req:${_e(requestId)}|reason';

  static String requestForPerson(String requestId) =>
      'req:${_e(requestId)}|for_person';

  /// The root key sent to a device being linked (ADR-007).
  static String link(String sessionId, String deviceId) =>
      'link:${_e(sessionId)}|device:${_e(deviceId)}';
}
