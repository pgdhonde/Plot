import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';

void main() {
  test('owner re-wraps a field key; recipient decrypts the value', () async {
    final crypto = CryptoService();
    final owner = await crypto.generateKeyPair();
    final recipient = await crypto.generateKeyPair();
    final ownerPub = await owner.extractPublicKey();

    final field = await crypto.encryptField(
      fieldKey: 'Address / location',
      plaintext: 'Flat 4601, Worli',
      recipientPublicKey: ownerPub,
      senderKeyPair: owner,
    );

    final rewrapped = await crypto.rewrapDekForRecipient(
      wrappedDek: field.wrappedDek,
      ownKeyPair: owner,
      recipientPublicKey: await recipient.extractPublicKey(),
    );

    final value = await crypto.decryptField(
      field: EncryptedField(
        fieldKey: field.fieldKey,
        ciphertext: field.ciphertext,
        nonce: field.nonce,
        wrappedDek: rewrapped,
        keyVersion: 1,
      ),
      recipientKeyPair: recipient,
      senderPublicKey: ownerPub,
    );
    expect(value, 'Flat 4601, Worli');
  });
}
