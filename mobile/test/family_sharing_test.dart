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
import 'package:tijori/models/share_models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/share_widgets.dart';

Map<String, dynamic> _record(String id, String owner, {String ownerName = ''}) =>
    {
      'id': id,
      'family_id': 'f1',
      'category': 'property',
      'subtype_meta': '',
      'title_meta': 'Record $id',
      'owner_user_id': owner,
      'owner_name': ownerName,
      'fields': <Object>[],
    };

AppState _state(Object? Function(http.Request) respond) => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient(
          (r) async => http.Response(jsonEncode(respond(r) ?? []), 200),
        ),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );

SharedWithMeItem _item(String id, String family, {String title = ''}) =>
    SharedWithMeItem(
      recordId: id,
      category: 'property',
      subtype: '',
      title: title,
      sharedBy: 'Asha',
      fields: const ['Address / location'],
      expiresAt: null,
      familyId: 'id-$family',
      familyName: family,
    );

void main() {
  test('own records and records shared by family members are kept apart',
      () async {
    final state = _state((r) => r.url.path == '/api/v1/families/f1/records'
        ? [_record('mine', 'u1'), _record('theirs', 'u2', ownerName: 'Asha')]
        : null);
    state.userId = 'u1';
    state.activeFamily =
        Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'member');

    await state.loadRecords();

    expect([for (final r in state.records) r.id], ['mine']);
    expect([for (final r in state.sharedInFamily) r.id], ['theirs']);
    expect(state.sharedInFamily.single.ownerName, 'Asha');
    expect(state.sharedForCategory('property').single.id, 'theirs');
  });

  test('shared-with-you items carry their family', () {
    final item = SharedWithMeItem.fromJson({
      'record_id': 'r1',
      'family_id': 'f9',
      'family_name': 'Kulkarni',
      'category': 'insurance',
      'title_meta': '',
      'shared_by': 'Asha',
      'field_scope': ['Insurer'],
    });
    expect(item.familyId, 'f9');
    expect(item.familyName, 'Kulkarni');
  });

  testWidgets('shared with you is grouped by family, connected entries nested',
      (tester) async {
    final state = _state((r) => r.url.path == '/api/v1/records/home/links'
        ? [
            {
              'id': 'l1',
              'from_record': 'home',
              'to_record': 'cover',
              'relationship': 'cover',
            },
          ]
        : null);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SharedWithYouList(items: [
              _item('home', 'Kulkarni', title: 'Pune flat'),
              _item('cover', 'Kulkarni', title: 'Home cover'),
              _item('car', 'Mehta', title: 'Car'),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Kulkarni family'), findsOneWidget);
    expect(find.text('Mehta family'), findsOneWidget);
    expect(find.text('property · connected'), findsOneWidget); // Home cover
    expect(find.text('Home cover'), findsOneWidget); // only once, nested

    // Filtering to one family hides the other.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Mehta'));
    await tester.pumpAndSettle();
    expect(find.text('Pune flat'), findsNothing);
    expect(find.text('Car'), findsOneWidget);
  });
}
