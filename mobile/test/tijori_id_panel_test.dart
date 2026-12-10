// ADR-022: the Tijori ID is permanent; the user can only pause partner
// requests. No Replace or Turn off anywhere.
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
import 'package:tijori/models/inbox_models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/tijori_id_panel.dart';

void main() {
  late List<http.Request> requests;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
  });

  Future<void> pump(WidgetTester tester, TijoriIdInfo start) async {
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          requests.add(r);
          if (r.method == 'PUT' && r.url.path.endsWith('/me/tijori-id/pause')) {
            final paused = (jsonDecode(r.body) as Map)['paused'] as bool;
            return http.Response(
                jsonEncode({'tijori_id': 'TJ-ABCDE-12345', 'paused': paused}), 200);
          }
          return http.Response('{"detail":"not found"}', 404);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    var info = start;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: TijoriIdPanel(
                info: info,
                onChanged: (next) => setState(() => info = next),
              ),
            ),
          ),
        ),
      ),
    ));
  }

  testWidgets('shows the ID with no way to replace or turn it off',
      (tester) async {
    await pump(tester, const TijoriIdInfo(id: 'TJ-ABCDE-12345'));
    expect(find.text('TJ-ABCDE-12345'), findsOneWidget);
    expect(find.textContaining('Replace'), findsNothing);
    expect(find.text('Turn off'), findsNothing);
    expect(find.textContaining('Create my Tijori ID'), findsNothing);
    expect(find.byKey(const ValueKey('pause-partner-requests')), findsOneWidget);
  });

  testWidgets('pausing calls the server and keeps the same ID', (tester) async {
    await pump(tester, const TijoriIdInfo(id: 'TJ-ABCDE-12345'));
    await tester.tap(find.byKey(const ValueKey('pause-partner-requests')));
    await tester.pumpAndSettle();
    final put = requests.single;
    expect(put.method, 'PUT');
    expect(jsonDecode(put.body), {'paused': true});
    expect(find.text('TJ-ABCDE-12345'), findsOneWidget);
    expect(find.textContaining("Partners can't connect"), findsOneWidget);
    expect(
        tester.widget<SwitchListTile>(
            find.byKey(const ValueKey('pause-partner-requests'))).value,
        isTrue);
  });

  testWidgets('before encryption is set up there is no ID or switch',
      (tester) async {
    await pump(tester, const TijoriIdInfo());
    expect(find.textContaining('once encryption is set up'), findsOneWidget);
    expect(find.byKey(const ValueKey('pause-partner-requests')), findsNothing);
  });
}
