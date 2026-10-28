import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'dart:convert';

import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/app_lock.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/record_detail_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

Record _record(String owner) => Record(
      id: 'p1',
      familyId: 'f1',
      category: 'property',
      subtype: 'Apartment',
      title: 'Worli flat',
      ownerUserId: owner,
      fields: const [],
    );

Future<(AppState, List<http.Request>)> _pump(
    WidgetTester tester, String owner,
    {bool askBeforeDelete = true}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final calls = <http.Request>[];
  final record = _record(owner);
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) async {
        calls.add(req);
        if (req.url.path.endsWith('/auth/check-password')) {
          return (jsonDecode(req.body) as Map)['password'] == 'secret'
              ? http.Response('', 204)
              : http.Response('{"detail":"Incorrect password."}', 403);
        }
        return req.method == 'DELETE'
            ? http.Response('', 204)
            : http.Response('[]', 200);
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..userId = 'u1'
    ..passwordChecks = PasswordChecks(askBeforeDelete: askBeforeDelete)
    ..records = [record];
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  RecordDetailScreen(record: record, preloadedValues: const {}),
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pump(); // starts the route transition
  await tester.pump(const Duration(seconds: 2));
  return (state, calls);
}

void main() {
  testWidgets('the owner deletes a record after confirming', (tester) async {
    final (state, calls) = await _pump(tester, 'u1');

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete record'));
    await tester.pumpAndSettle();
    expect(find.text('Delete "Worli flat"?'), findsOneWidget);
    expect(find.textContaining('cannot be undone'), findsOneWidget);

    // Cancel keeps it.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'DELETE'), isEmpty);

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete record'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    // Then the password (ADR-009). A wrong one deletes nothing.
    expect(find.text('Deleting a record needs your password.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'wrong');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Wrong password. Nothing was changed.'), findsOneWidget);
    expect(calls.where((c) => c.method == 'DELETE'), isEmpty);
    expect(find.byType(RecordDetailScreen), findsOneWidget);
    // Let that message go so the next one shows.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete record'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'secret');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    final delete = calls.singleWhere((c) => c.method == 'DELETE');
    expect(delete.url.path, '/api/v1/records/p1');
    expect(state.records, isEmpty);
    // Back on the previous screen, with a confirmation.
    expect(find.byType(RecordDetailScreen), findsNothing);
    expect(find.text('"Worli flat" was deleted'), findsOneWidget);
  });

  testWidgets('with the delete check off, no password is asked',
      (tester) async {
    final (state, calls) = await _pump(tester, 'u1', askBeforeDelete: false);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete record'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your password'), findsNothing);
    expect(calls.where((c) => c.url.path.endsWith('check-password')), isEmpty);
    expect(calls.where((c) => c.method == 'DELETE'), hasLength(1));
    expect(state.records, isEmpty);
  });

  testWidgets('a record shared with me has no delete option', (tester) async {
    await _pump(tester, 'someone-else');
    expect(find.byTooltip('More'), findsNothing);
  });
}
