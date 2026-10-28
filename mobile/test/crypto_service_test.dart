import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';

void main() {
  final crypto = CryptoService();

  test('encrypt then decrypt round-trips (owner to self)', () async {
    final kp = await crypto.generateKeyPair();
    final pub = await kp.extractPublicKey();

    const secret = 'Parel, Mumbai · 24,000,000 INR';
    final ef = await crypto.encryptField(
      recordId: 'r1',
      fieldKey: 'Address / location',
      plaintext: secret,
      recipientPublicKey: pub,
      senderKeyPair: kp,
    );

    // Ciphertext must not contain the plaintext.
    expect(ef.ciphertext.contains('Parel'), isFalse);

    final clear = await crypto.decryptField(
      recordId: 'r1',
      field: ef,
      recipientKeyPair: kp,
      senders: [pub],
    );
    expect(clear, secret);
  });

  test('each field uses a unique nonce', () async {
    final kp = await crypto.generateKeyPair();
    final pub = await kp.extractPublicKey();
    final a = await crypto.encryptField(
        recordId: 'r1',
        fieldKey: 'x',
        plaintext: 'same',
        recipientPublicKey: pub,
        senderKeyPair: kp);
    final b = await crypto.encryptField(
        recordId: 'r1',
        fieldKey: 'x',
        plaintext: 'same',
        recipientPublicKey: pub,
        senderKeyPair: kp);
    expect(a.nonce == b.nonce, isFalse);
    expect(a.ciphertext == b.ciphertext, isFalse);
  });

  test('sharing: re-wrap to another recipient and decrypt', () async {
    final owner = await crypto.generateKeyPair();
    final ownerPub = await owner.extractPublicKey();
    final adviser = await crypto.generateKeyPair();
    final adviserPub = await adviser.extractPublicKey();

    // Owner encrypts a field wrapped to the adviser (as a share would).
    const secret = 'shared value';
    final ef = await crypto.encryptField(
      recordId: 'r1',
      fieldKey: 'Address / location',
      plaintext: secret,
      recipientPublicKey: adviserPub,
      senderKeyPair: owner,
    );

    // Adviser decrypts using their private key + owner's public key.
    final clear = await crypto.decryptField(
      recordId: 'r1',
      field: ef,
      recipientKeyPair: adviser,
      senders: [ownerPub],
    );
    expect(clear, secret);
    // Ignore unused var lint for ownerPub in some analyzers.
    expect(ownerPub.bytes.isNotEmpty, isTrue);
  });
}
