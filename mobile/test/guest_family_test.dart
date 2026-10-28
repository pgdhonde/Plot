import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

// ADR-003: families that put me on their people list show in the switcher;
// inside one I see only what they shared with me.

const _families = [
  {'id': 'g1', 'name_meta': 'Gawaner', 'region': 'IN', 'role': 'guest'},
  {'id': 'f1', 'name_meta': 'Dhonde', 'region': 'IN', 'role': 'owner'},
];

const _sharedRecord = {
  'id': 'r1',
  'family_id': 'g1',
  'category': 'insurance',
  'subtype_meta': 'Health',
  'title_meta': 'Star Health policy',
  'owner_user_id': 'someone',
  'owner_name': 'Shailesh',
  'fields': [],
};

(AppState, List<String>) _state() {
  final paths = <String>[];
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) async {
        paths.add(req.url.path);
        final body = switch (req.url.path) {
          '/api/v1/families' => _families,
          '/api/v1/families/g1/records' => [_sharedRecord],
          _ => <Object>[],
        };
        return http.Response(jsonEncode(body), 200);
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )..userId = 'me';
  return (state, paths);
}

void main() {
  test('starts in my own family, even if a guest family is listed first',
      () async {
    final (state, _) = _state();
    await state.loadFamilies();
    expect(state.families.map((f) => f.isGuest), [true, false]);
    expect(state.activeFamily!.id, 'f1');
  });

  test('a guest family shows only what was shared, and nothing else is asked',
      () async {
    final (state, paths) = _state();
    await state.loadFamilies();
    paths.clear();
    await state.switchFamily(state.families.first);

    expect(state.records, isEmpty);
    expect(state.sharedInFamily.map((r) => r.title), ['Star Health policy']);
    // Their people, tasks, plans and links are not requested.
    expect(paths, ['/api/v1/families/g1/records']);
    expect(
      () => state.createRecord(
          categoryId: 'insurance', subtype: '', title: 'x', fieldValues: {}),
      throwsA(isA<StateError>()),
    );
  });

  testWidgets('switcher lists families that share with me', (tester) async {
    final (state, _) = _state();
    await tester.runAsync(state.loadFamilies);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showFamilySwitcher(context),
              child: const Text('switch'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('switch'));
    await tester.pumpAndSettle();
    expect(find.text('Dhonde family'), findsOneWidget);
    expect(find.text('FAMILIES THAT SHARE WITH YOU'), findsOneWidget);
    expect(find.text('Gawaner family'), findsOneWidget);
    expect(find.text('You see only what they share with you'), findsOneWidget);
  });

  testWidgets('home in a guest family shows the shared records',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final (state, _) = _state();
    await tester.runAsync(() async {
      await state.loadFamilies();
      await state.switchFamily(state.families.first);
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: const Scaffold(body: DashboardScreen()),
      ),
    ));
    await tester.pump();
    expect(find.textContaining('Gawaner family added you'), findsOneWidget);
    expect(find.text('Star Health policy'), findsOneWidget);
    expect(find.textContaining('Shared by Shailesh'), findsOneWidget);
    expect(find.text('Back to your own family'), findsOneWidget);
  });
}
