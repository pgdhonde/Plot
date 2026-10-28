// ADR-005 F2: envelope v2. Values are bound to where they belong and to who
// wrote them; a server that moves or forges values is caught on the device.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';

/// The test's own copy of the v1 envelope (no version byte, no context),
/// to make values as older app versions did.
Future<SealedBytes> _sealV1(
    List<int> data, SimpleKeyPair sender, SimplePublicKey recipient) async {
  final aead = AesGcm.with256bits();
  final dek = await aead.newSecretKey();
  final box = await aead.encrypt(data, secretKey: dek);
  final shared = await X25519()
      .sharedSecretKey(keyPair: sender, remotePublicKey: recipient);
  final kek = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: shared,
    info: utf8.encode('tijori-dek-wrap-v1'),
    nonce: utf8.encode('tijori'),
  );
  final wrap = await aead.encrypt(await dek.extractBytes(), secretKey: kek);
  return SealedBytes(
    ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
    nonce: base64Encode(box.nonce),
    wrappedDek: base64Encode([
      ...(await sender.extractPublicKey()).bytes,
      ...wrap.nonce,
      ...wrap.cipherText,
      ...wrap.mac.bytes,
    ]),
  );
}

Matcher get _refused => throwsA(anything);

void main() {
  final crypto = CryptoService();
  late SimpleKeyPair me;
  late SimplePublicKey myKey;
  late SimpleKeyPair asha;
  late SimplePublicKey ashaKey;
  late SimpleKeyPair stranger;

  setUp(() async {
    me = await crypto.generateKeyPair();
    myKey = await me.extractPublicKey();
    asha = await crypto.generateKeyPair();
    ashaKey = await asha.extractPublicKey();
    stranger = await crypto.generateKeyPair();
  });

  Future<EncryptedField> field(String recordId, String key, String value) =>
      crypto.encryptField(
        recordId: recordId,
        fieldKey: key,
        plaintext: value,
        recipientPublicKey: myKey,
        senderKeyPair: me,
      );

  test('the v2 format: version byte, 93-byte wrap, key version 2', () async {
    final f = await field('r1', 'Nominee', 'Asha');
    final raw = base64Decode(f.wrappedDek);
    expect(raw.length, 93);
    expect(raw[0], 2);
    expect(f.keyVersion, 2);
  });

  test('a value moved to another field or record is refused', () async {
    final f = await field('r1', 'Nominee', 'Asha Dhonde');
    expect(
        await crypto.decryptField(
            recordId: 'r1', field: f, recipientKeyPair: me, senders: [myKey]),
        'Asha Dhonde');

    // Same ciphertext, filed under another field.
    final moved = EncryptedField(
      fieldKey: 'Policy number',
      ciphertext: f.ciphertext,
      nonce: f.nonce,
      wrappedDek: f.wrappedDek,
      keyVersion: f.keyVersion,
    );
    await expectLater(
        crypto.decryptField(
            recordId: 'r1', field: moved, recipientKeyPair: me, senders: [myKey]),
        _refused);
    // Same field name, another record.
    await expectLater(
        crypto.decryptField(
            recordId: 'r2', field: f, recipientKeyPair: me, senders: [myKey]),
        _refused);
  });

  test('a file name swapped with its content, or another file, is refused',
      () async {
    final name = await crypto.encryptBytes(
      data: utf8.encode('Sale deed.pdf'),
      context: SealContext.attachment('r1', 'a1', 'name'),
      recipientPublicKey: myKey,
      senderKeyPair: me,
    );
    Future<List<int>> open(String context) => crypto.decryptBytes(
        sealed: name, context: context, recipientKeyPair: me, senders: [myKey]);
    expect(utf8.decode(await open(SealContext.attachment('r1', 'a1', 'name'))),
        'Sale deed.pdf');
    await expectLater(
        open(SealContext.attachment('r1', 'a1', 'content')), _refused);
    await expectLater(open(SealContext.attachment('r1', 'a2', 'name')), _refused);
    await expectLater(open(SealContext.attachment('r9', 'a1', 'name')), _refused);
  });

  test('a value written by an unexpected key is refused', () async {
    // The server plants a value sealed by its own key, wrapped to me.
    final forged = await crypto.encryptBytes(
      data: utf8.encode('Send money to account 999'),
      context: SealContext.activity('r1', 't1', 'content'),
      recipientPublicKey: myKey,
      senderKeyPair: stranger,
    );
    await expectLater(
      crypto.decryptBytes(
          sealed: forged,
          context: SealContext.activity('r1', 't1', 'content'),
          recipientKeyPair: me,
          senders: [myKey, ashaKey]),
      throwsA(isA<EnvelopeException>()),
    );
  });

  test('sharing: Asha opens my value only as written by me', () async {
    final f = await field('r1', 'Nominee', 'Asha Dhonde');
    final forAsha = await crypto.rewrapDekForRecipient(
      wrappedDek: f.wrappedDek,
      context: SealContext.field('r1', 'Nominee'),
      ownKeyPair: me,
      recipientPublicKey: ashaKey,
    );
    final shared = EncryptedField(
      fieldKey: 'Nominee',
      ciphertext: f.ciphertext,
      nonce: f.nonce,
      wrappedDek: forAsha,
      keyVersion: 2,
    );
    expect(
        await crypto.decryptField(
            recordId: 'r1',
            field: shared,
            recipientKeyPair: asha,
            senders: [myKey]),
        'Asha Dhonde');
    // If the server claims someone else owns the record, it doesn't open.
    await expectLater(
        crypto.decryptField(
            recordId: 'r1',
            field: shared,
            recipientKeyPair: asha,
            senders: [await stranger.extractPublicKey()]),
        throwsA(isA<EnvelopeException>()));
  });

  test('a wrap made for another reader does not open', () async {
    final f = await field('r1', 'Nominee', 'Asha Dhonde');
    await expectLater(
        crypto.decryptField(
            recordId: 'r1', field: f, recipientKeyPair: asha, senders: [myKey]),
        _refused);
  });

  group('older v1 values', () {
    test('still open, but only from the expected sender', () async {
      final v1 = await _sealV1(utf8.encode('Old value'), me, myKey);
      expect(base64Decode(v1.wrappedDek).length, 92);
      expect(
          utf8.decode(await crypto.decryptBytes(
              sealed: v1,
              context: 'anything',
              recipientKeyPair: me,
              senders: [myKey])),
          'Old value');
      await expectLater(
          crypto.decryptBytes(
              sealed: v1,
              context: 'anything',
              recipientKeyPair: me,
              senders: [ashaKey]),
          throwsA(isA<EnvelopeException>()));
    });

    test('sharing a v1 value keeps it v1 so the reader can open it',
        () async {
      final v1 = await _sealV1(utf8.encode('Old shared'), me, myKey);
      final forAsha = await crypto.rewrapDekForRecipient(
        wrappedDek: v1.wrappedDek,
        context: SealContext.field('r1', 'Nominee'),
        ownKeyPair: me,
        recipientPublicKey: ashaKey,
      );
      expect(base64Decode(forAsha).length, 92);
      expect(
          utf8.decode(await crypto.decryptBytes(
              sealed: SealedBytes(
                  ciphertext: v1.ciphertext,
                  nonce: v1.nonce,
                  wrappedDek: forAsha),
              context: SealContext.field('r1', 'Nominee'),
              recipientKeyPair: asha,
              senders: [myKey])),
          'Old shared');
    });
  });

  test('unknown formats are refused', () async {
    final f = await field('r1', 'Nominee', 'x');
    final raw = base64Decode(f.wrappedDek);
    final bumped = [9, ...raw.sublist(1)];
    await expectLater(
      crypto.decryptBytes(
          sealed: SealedBytes(
              ciphertext: f.ciphertext,
              nonce: f.nonce,
              wrappedDek: base64Encode(bumped)),
          context: SealContext.field('r1', 'Nominee'),
          recipientKeyPair: me,
          senders: [myKey]),
      throwsA(isA<EnvelopeException>()),
    );
  });

  test('the shared test vector still opens (see '
      'backend/tests/test_envelope_v2_vector.py)', () async {
    final sender = await X25519()
        .newKeyPairFromSeed(List.generate(32, (i) => i + 1));
    final reader = await X25519()
        .newKeyPairFromSeed(List.generate(32, (i) => 100 + i));
    final field = EncryptedField.fromJson(const {
      'field_key': 'Policy number',
      'ciphertext': 'DvdQE/zVCWNyVvBFdjwYd4AgR81iyTeCTQ3LL9I=',
      'nonce': 'wksNW14lGYcsAaIM',
      'wrapped_dek': 'AgejfLwUIJPIt1XcGxDobLQmN0rRaqhT7QvfwLK4bRx8KcMwb7FOoGDS'
          'jXBaOzRs1ZvOzR87s1k27KKWVt1Tylm7kqH70yN101wVEcSiFVWOWw0V53DZ5Wth'
          'KlZk',
      'key_version': 2,
    });
    expect(
        await crypto.decryptField(
            recordId: '0123456789abcdef0123456789abcdef',
            field: field,
            recipientKeyPair: reader,
            senders: [await sender.extractPublicKey()]),
        'POL-998877-ZX');
  });

  test('labels: a "|" in a field name cannot fake another place', () {
    expect(SealContext.field('r1', 'a|fld:b'),
        isNot(SealContext.field('r1|fld:a', 'b')));
    expect(SealContext.field('r1', 'Policy number'),
        'rec:r1|fld:Policy%20number');
    expect(SealContext.activity('r1', 't1', 'evidence'),
        'rec:r1|act:t1|evidence');
  });
}
