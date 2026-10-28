import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';

void main() {
  test('attachment bytes round-trip and are not readable in transit', () async {
    final crypto = CryptoService();
    final keyPair = await crypto.generateKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final rng = Random(7);
    final data = Uint8List.fromList([
      ...'MAINTENANCE BILL Flat 1203'.codeUnits,
      ...List.generate(50000, (_) => rng.nextInt(256)),
    ]);

    final sealed = await crypto.encryptBytes(
      data: data,
      context: 'rec:r1|att:a1|content',
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    expect(sealed.ciphertext.contains('MAINTENANCE'), isFalse);

    final opened = await crypto.decryptBytes(
        sealed: sealed,
        context: 'rec:r1|att:a1|content',
        recipientKeyPair: keyPair,
        senders: [publicKey]);
    expect(opened, data);
  });

  test('tampered attachment is rejected', () async {
    final crypto = CryptoService();
    final keyPair = await crypto.generateKeyPair();
    final sealed = await crypto.encryptBytes(
      data: Uint8List.fromList(List.filled(64, 1)),
      context: 'x',
      recipientPublicKey: await keyPair.extractPublicKey(),
      senderKeyPair: keyPair,
    );
    final chars = sealed.ciphertext.split('');
    chars[5] = chars[5] == 'A' ? 'B' : 'A';
    final tampered = SealedBytes(
      ciphertext: chars.join(),
      nonce: sealed.nonce,
      wrappedDek: sealed.wrappedDek,
    );
    expect(
      () async => crypto.decryptBytes(
          sealed: tampered,
          context: 'x',
          recipientKeyPair: keyPair,
          senders: [await keyPair.extractPublicKey()]),
      throwsA(anything),
    );
  });
}
