import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/connected_information_section.dart';

Record _rec(String id, String category, String title) => Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: title,
      ownerUserId: 'u1',
      fields: const [],
    );

void main() {
  testWidgets('a saved bank account can be linked instead of retyped',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    final requests = <http.Request>[];
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          requests.add(r);
          if (r.method == 'POST' && r.url.path.endsWith('/links')) {
            return http.Response(
              jsonEncode({
                'id': 'l1',
                'from_record': 'home',
                'to_record': 'hdfc',
                'relationship': 'bank',
              }),
              201,
            );
          }
          return http.Response('[]', 200);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    final home = _rec('home', 'property', 'Pune flat');
    state.records = [home, _rec('hdfc', 'bank', 'HDFC savings')];

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ConnectedInformationSection(record: home),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Linked bank account'));
    await tester.pumpAndSettle();
    expect(find.text('HDFC savings'), findsOneWidget);
    expect(find.text('Enter new details'), findsOneWidget);

    await tester.tap(find.text('HDFC savings'));
    await tester.pumpAndSettle();

    final link = requests.singleWhere((r) => r.method == 'POST');
    expect(link.url.path, '/api/v1/records/home/links');
    expect(jsonDecode(link.body), {'to_record': 'hdfc', 'relationship': 'bank'});
  });
}
