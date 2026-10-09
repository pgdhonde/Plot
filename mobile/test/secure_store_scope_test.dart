import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/secure_store.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('each account sees only its own keys on a shared device', () async {
    final store = SecureStore();
    store.scopeToUser('reeba');
    await store.saveAccountPublicKey('REEBA-KEY');

    store.scopeToUser('pournima');
    expect(await store.readAccountPublicKey(), isNull);
    await store.saveAccountPublicKey('POURNIMA-KEY');

    store.scopeToUser('reeba');
    expect(await store.readAccountPublicKey(), 'REEBA-KEY');
  });

  test('keys saved before per-account storage move to their owner', () async {
    // An identity stored by an older app version (no account scope).
    FlutterSecureStorage.setMockInitialValues({
      'tijori.crypto.account.public_key': 'OLD-KEY',
    });
    final store = SecureStore();
    expect(await store.readUnscopedAccountPublicKey(), 'OLD-KEY');
    store.scopeToUser('pournima');
    await store.adoptUnscopedIdentity();
    expect(await store.readAccountPublicKey(), 'OLD-KEY');
    expect(await store.readUnscopedAccountPublicKey(), isNull);
  });
}
