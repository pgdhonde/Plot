import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/devices_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

void main() {
  testWidgets('lists devices; removing one needs the password',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final removed = <String>[];
    var laptopActive = true;
    final old = DateTime.now().subtract(const Duration(days: 200));
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((req) async {
          final path = req.url.path.replaceFirst('/api/v1', '');
          if (path == '/devices') {
            return http.Response(
                jsonEncode({
                  'devices': [
                    {
                      'id': 'd1',
                      'device_name': 'Pixel 8',
                      'device_public_key': '',
                      'status': 'active',
                      'this_device': true,
                      'created_at': '2026-10-01T10:00:00Z',
                      'last_seen_at': DateTime.now().toIso8601String(),
                    },
                    {
                      'id': 'd2',
                      'device_name': 'Windows laptop',
                      'device_public_key': '',
                      'status': laptopActive ? 'active' : 'revoked',
                      'created_at': '2026-03-01T10:00:00Z',
                      'last_seen_at': old.toIso8601String(),
                    },
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'});
          }
          if (path == '/devices/d2/remove') {
            if ((jsonDecode(req.body) as Map)['password'] != 'secret') {
              return http.Response('{"detail":"Wrong password."}', 403);
            }
            removed.add('d2');
            laptopActive = false;
            return http.Response('{"status":"removed","device_id":"d2"}', 200);
          }
          return http.Response('[]', 200);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
          theme: TijoriTheme.build(), home: const DevicesScreen()),
    ));
    await tester.pumpAndSettle();

    expect(find.text('2 of 5 devices can open your details.'), findsOneWidget);
    expect(find.textContaining('This device'), findsOneWidget);
    expect(find.textContaining('Still yours?'), findsOneWidget);
    // Only the other device can be removed from here.
    expect(find.text('Remove'), findsOneWidget);

    Future<void> removeWith(String password) async {
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Password'), password);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    await removeWith('wrong');
    expect(find.text('Wrong password. Nothing was changed.'), findsOneWidget);
    expect(removed, isEmpty);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await removeWith('secret');
    expect(removed, ['d2']);
    expect(find.text('1 of 5 devices can open your details.'), findsOneWidget);
    expect(find.text('Removed'), findsOneWidget);
  });
}
