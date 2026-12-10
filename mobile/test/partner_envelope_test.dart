import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';

/// A field sealed by the reference partner client
/// (backend/tools/partner_send.py) must open with the app's own code.
/// If this fails, vendors following the published envelope can't deliver.
/// Vendors have no registered key, so the app opens deliveries as
/// unverified and re-seals them as the user's own on accept (ADR-005 F2).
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

    final value = utf8.decode(await CryptoService().openUnverifiedDelivery(
      sealed: SealedBytes(
        ciphertext: field.ciphertext,
        nonce: field.nonce,
        wrappedDek: field.wrappedDek,
      ),
      recipientKeyPair: recipient,
    ));

    expect(value, 'Sale deed - Flat 1203');

    // It is not this account's own value: the normal path refuses it.
    await expectLater(
      CryptoService().decryptField(
        recordId: 'r1',
        field: field,
        recipientKeyPair: recipient,
        senders: [await recipient.extractPublicKey()],
      ),
      throwsA(isA<EnvelopeException>()),
    );
  });

  // ADR-017: envelope v2 sealed by backend/tools/partner_send.py (seal_v2,
  // with fixed keys and nonces). Bound to the delivery and file, so it only
  // opens at the place it was sealed for.
  group('partner delivery, envelope v2', () {
    const deliveryId = '0123456789abcdef0123456789abcdef';
    const fileId = 'fedcba9876543210fedcba9876543210';
    final recipient = SimpleKeyPairData(
      base64Decode('ZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXp7fH1+f4CBgoM='),
      publicKey: SimplePublicKey(
        base64Decode('fZwkMWU5glwYluV/KBl3Rnk85gy+461H2p0HuF+lXio='),
        type: KeyPairType.x25519,
      ),
      type: KeyPairType.x25519,
    );
    const field = SealedBytes(
      ciphertext: 'Y8/2Qy41+ZK/pI7cSsgBiQTfktmJ+cwBd/dDcqcALQ==',
      nonce: 'CQkJCQkJCQkJCQkJ',
      wrappedDek: 'AhO+T+rq8gTH/TNY/JwAchiB0XQngSgifsZ0839/6XttCgoKCgoKCgoKCgoK'
          'TcPB9vg/avy8dOvZNkuPW7UFgaUNgt6x6d0gmXO34TCOfUeT3btMCi3aGQHJRR6m',
    );
    const name = SealedBytes(
      ciphertext: 'vfSMIBQPCdYlnIkNyvnh/IZzuSG0OU4+rcFA+EPUnvmw',
      nonce: 'CwsLCwsLCwsLCwsL',
      wrappedDek: 'AlfbSzWfI65eFG5OJRIFZwRyJQY0jBUMFHU9DJM9BNQhDAwMDAwMDAwMDAwM'
          'N/NXEOrWlAuIZO7Nr/r0cWqZkPxjD6wcMrC9BsqkwlJht66pw9bhKiVhIgR/CePu',
    );
    const content = SealedBytes(
      ciphertext: 'HqIUyEO+LFIGzsfMTHOGdqfmFZ5zbAKvXnxK+RY=',
      nonce: 'DQ0NDQ0NDQ0NDQ0N',
      wrappedDek: 'AnOy2LdqqbU2YAMryPXYvuOjrk47On/Umt6B9zR6NKpoDg4ODg4ODg4ODg4O'
          'uivFLDRg0pPE73GCFraVTSVc9FrKxMZ41KdCuLFs8IVzt6H12WoTTZ/QxSETJYdE',
    );

    Future<String> open(SealedBytes s, String? context) async =>
        utf8.decode(await CryptoService().openUnverifiedDelivery(
          sealed: s,
          recipientKeyPair: recipient,
          context: context,
        ));

    test('field, file name and content open at their place', () async {
      expect(
        await open(field,
            SealContext.deliveryField(deliveryId, 'Acknowledgement no.')),
        '123456789012345',
      );
      expect(
        await open(name, SealContext.deliveryFile(deliveryId, fileId, 'name')),
        'ITR-V 2025-26.pdf',
      );
      expect(
        await open(
            content, SealContext.deliveryFile(deliveryId, fileId, 'content')),
        '%PDF-1.4 test',
      );
    });

    test('a value moved elsewhere does not open', () async {
      await expectLater(
        open(field, SealContext.deliveryField(deliveryId, 'Other field')),
        throwsA(anything),
      );
      await expectLater(
        open(name, SealContext.deliveryFile(deliveryId, fileId, 'content')),
        throwsA(anything),
      );
      await expectLater(
        open(field,
            SealContext.deliveryField('f' * 32, 'Acknowledgement no.')),
        throwsA(anything),
      );
      // v2 needs to know its place.
      await expectLater(
          open(field, null), throwsA(isA<EnvelopeException>()));
    });
  });

  // ADR-017 slice 3: the test values published in PARTNER_API.md ("Sharing
  // and requests"), made by partner_send.seal_v2 with fixed inputs. The app's
  // own contexts must give the same strings partners use.
  group('sharing and requests, published test values', () {
    SimpleKeyPairData pair(String priv, String pub) => SimpleKeyPairData(
          base64Decode(priv),
          publicKey:
              SimplePublicKey(base64Decode(pub), type: KeyPairType.x25519),
          type: KeyPairType.x25519,
        );
    final firm = pair('ZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXp7fH1+f4CBgoM=',
        'fZwkMWU5glwYluV/KBl3Rnk85gy+461H2p0HuF+lXio=');
    final customer = pair('ERERERERERERERERERERERERERERERERERERERERERE=',
        'e06Qm75//kTEZaIgA31gjuNYl9Me+XLwf3SJLLD3PxM=');

    test('a shared field opens with the firm key, sent by the customer',
        () async {
      const sealed = SealedBytes(
        ciphertext: 'E7+GM14y/Jmy0tRBrhNbposDBzOMKg3FO6k=',
        nonce: 'CQkJCQkJCQkJCQkJ',
        wrappedDek: 'AntOkJu+f/5ExGWiIAN9YI7jWJfTHvly8H90iSyw9z8TCgoKCgoKCgoKCgoK'
            '1JCfHEHyb7g5dfNhlJ8IuvNS/m6uQ1aw4ABIzRvmNYuW9zbNsgOts5sHtSqvD/1R',
      );
      final ctx = SealContext.shareField(
          'fedcba9876543210fedcba9876543210', 'PAN number');
      expect(ctx, 'shr:fedcba9876543210fedcba9876543210|fld:PAN%20number');
      // The sender inside the wrapped key is the customer's account key.
      expect(base64Encode(base64Decode(sealed.wrappedDek).sublist(1, 33)),
          'e06Qm75//kTEZaIgA31gjuNYl9Me+XLwf3SJLLD3PxM=');
      final value = await CryptoService().openUnverifiedDelivery(
          sealed: sealed, recipientKeyPair: firm, context: ctx);
      expect(utf8.decode(value), 'ABCDE1234F');
    });

    test('a request item name opens on the customer phone', () async {
      const sealed = SealedBytes(
        ciphertext: 'FJK3Gjsy+Irg+83OP6UUR5goME41F203739Tk83n8oRU0kriHno=',
        nonce: 'CQkJCQkJCQkJCQkJ',
        wrappedDek: 'AhO+T+rq8gTH/TNY/JwAchiB0XQngSgifsZ0839/6XttCgoKCgoKCgoKCgoK'
            'U+WlczrVIpFylC6+4pQrZcRtSZIPSzq9E3LzxhtGmcUsA13aAQuexVGoBQ+UpTj1',
      );
      final ctx =
          SealContext.requestItemName('00112233445566778899aabbccddeeff', '1');
      expect(ctx, 'req:00112233445566778899aabbccddeeff|item:1|name');
      final value = await CryptoService().openUnverifiedDelivery(
          sealed: sealed, recipientKeyPair: customer, context: ctx);
      expect(utf8.decode(value), 'Form 16 for FY 2025-26');
      // Sealed to the customer: the firm key can't open it.
      await expectLater(
          CryptoService().openUnverifiedDelivery(
              sealed: sealed, recipientKeyPair: firm, context: ctx),
          throwsA(anything));
    });
  });
}
