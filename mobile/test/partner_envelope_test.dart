import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';

/// A field sealed by the reference partner client
/// (backend/tools/partner_send.py) must decrypt with the app's own code.
/// If this fails, vendors following the published envelope can't deliver.
void main() {
  test('vendor-sealed field decrypts on device', () async {
    final recipient = SimpleKeyPairData(
      base64Decode('YFRmkS/DhJeV3piAchSQK3fKhkAsAivPEUIcxRiDKHI='),
      publicKey: SimplePublicKey(
        base64Decode('z/hk7O+oeCYOO1RkuJ+pxbUtBjaidaasGyc1NV4Boxg='),
        type: KeyPairType.x25519,
      ),
      type: KeyPairType.x25519,
    );
    final field = EncryptedField.fromJson(const {
      'field_key': 'Document name',
      'ciphertext': 'suaRY/DKOQLpsZw3Z6/HigsQp22g7Vm4mdqZaEe8zyRSyX2NQQ==',
      'nonce': 'QVbwTrSakrX3DIVU',
      'wrapped_dek':
          '0Wu8pLvQpwggXDkS8SDIKVekgi4r7AneCa43BIq4VTTExR8evPA6zGSHwO0Ud+WEwkqrxPemWM/TV5LLc0AKFpJgNjuLeGInu2XUJS0CrX9t3GM6hZHPRdvLaxg=',
      'key_version': 1,
    });

    final value = await CryptoService().decryptField(
      field: field,
      recipientKeyPair: recipient,
      senderPublicKey: await recipient.extractPublicKey(),
    );

    expect(value, 'Sale deed - Flat 1203');
  });
}
