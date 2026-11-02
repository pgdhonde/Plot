import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('a removed device is refused at sign-in and deletes its keys',
      () async {
    final store = SecureStore();
    // This phone has keys for the account from before it was removed.
    await store.saveUserIdForEmail('asha@example.com', 'u1');
    store.scopeToUser('u1');
    await store.saveDeviceId('dev-removed');
    await store.saveDeviceWrappedUrk('wrapped', 'nonce');
    store.scopeToUser(null);

    final sent = <Map>[];
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/auth/login')) {
            sent.add(jsonDecode(r.body) as Map);
            return http.Response(
                '{"detail": "This device was removed from your account."}',
                401);
          }
          return http.Response('{}', 404);
        }),
      ),
      crypto: CryptoService(),
      store: store,
    );

    await state.login(email: 'asha@example.com', password: 'password123');
    await Future<void>.delayed(Duration.zero);

    // It said which device it was; the server refused it.
    expect(sent.single['device_id'], 'dev-removed');
    expect(state.authenticated, isFalse);
    expect(state.deviceWasRemoved, isTrue);
    // ...and this device's keys for that account are gone.
    store.scopeToUser('u1');
    expect(await store.readDeviceId(), isNull);
    expect(await store.readDeviceWrappedUrk(), isNull);
  });

  testWidgets('without keys, only the unlock screen: nothing of the family',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final requests = <String>[];
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          requests.add(r.url.path);
          return http.Response('[]', 200);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    )..cryptoRecoveryRequired = true;

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: const HomeShell()),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(UnlockThisDeviceScreen), findsOneWidget);
    expect(find.text('Unlock this device'), findsOneWidget);
    expect(find.text('Link with my phone'), findsOneWidget);
    expect(find.text('Use a backup code'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
    // No family screens, and nothing of the family was asked for.
    expect(find.byType(NavigationBar), findsNothing);
    expect(requests.where((p) => p.contains('/families')), isEmpty);
  });
}
