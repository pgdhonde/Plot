import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/people_screen.dart';
import 'package:tijori/screens/person_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/share_widgets.dart';

const _prashant = ContactItem(
  id: 'c1',
  email: 'pgdhonde@gmail.com',
  name: 'Prashant Dhonde',
  relation: 'family',
  relationship: 'Sibling',
  status: 'active',
  userId: 'u2',
  accountPublicKey: 'key2',
);
const _isha = ContactItem(
  id: 'c2',
  email: 'isha@example.com',
  name: 'Isha',
  relation: 'family',
  relationship: 'Spouse',
  status: 'active',
  userId: 'u3',
  accountPublicKey: 'key3',
);
const _pending = ContactItem(
  id: 'c3',
  email: 'later@example.com',
  name: 'Meera',
  relation: 'trusted',
  relationship: 'Lawyer',
  status: 'pending',
);

/// An app state talking to a fake server; [requests] records what was sent.
AppState _state(List<http.Request> requests,
    {List<ContactItem> contacts = const [_prashant, _isha, _pending],
    String role = 'owner'}) {
  return AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        requests.add(r);
        final path = r.url.path.replaceFirst('/api/v1', '');
        if (r.method == 'GET' && path == '/families/f1/contacts') {
          return http.Response(
            jsonEncode([
              for (final c in contacts)
                {
                  'id': c.id,
                  'email': c.email,
                  'name': c.name,
                  'relation': c.relation,
                  'relationship': c.relationship,
                  'status': c.status,
                  'user_id': c.userId,
                  'account_public_key': c.accountPublicKey,
                },
            ]),
            200,
          );
        }
        if (r.method == 'POST' && path == '/families/f1/contacts') {
          final body = jsonDecode(r.body) as Map;
          return http.Response(
            jsonEncode({
              'id': 'c9',
              'email': body['email'],
              'name': body['name'],
              'relation': body['relation'],
              'relationship': body['relationship'],
              'status': 'active',
              'user_id': 'u9',
              'account_public_key': 'key9',
            }),
            201,
          );
        }
        return http.Response(r.method == 'DELETE' ? '{}' : '[]', 200);
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..contacts = contacts
    ..userId = 'u1'
    ..activeFamily = Family(id: 'f1', name: 'Home', region: 'IN', role: role);
}

Future<void> _pump(WidgetTester tester, AppState state, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pumpAndSettle();
}

Record _record({bool withDetails = true}) => Record(
      id: 'r1',
      familyId: 'f1',
      category: 'property',
      subtype: '',
      title: 'House',
      ownerUserId: 'u1',
      fields: [
        if (withDetails)
          EncryptedField(
            fieldKey: 'Address',
            ciphertext: 'x',
            nonce: 'n',
            wrappedDek: 'w',
            keyVersion: 1,
          ),
      ],
    );

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('People list', () {
    testWidgets('a clean row per person, and no unexplained ✕', (tester) async {
      await _pump(tester, _state([]), const PeopleScreen());

      expect(find.text('Prashant Dhonde'), findsOneWidget);
      expect(find.text('Sibling · pgdhonde@gmail.com'), findsOneWidget);
      // Without the confirm step (features.dart) they are simply on
      // Tijori.
      expect(
          find.text(confirmPeopleEnabled ? 'Not confirmed yet' : 'On Tijori'),
          findsNWidgets(2));
      expect(find.text('Not on Tijori yet'), findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      // The name has the row's width: one line, not a squeezed column.
      final name = tester.getSize(find.text('Prashant Dhonde'));
      expect(name.width, greaterThan(100));
    });

    testWidgets('tapping a person opens their page with labelled actions',
        (tester) async {
      await _pump(tester, _state([]), const PeopleScreen());
      await tester.tap(find.text('Prashant Dhonde'));
      await tester.pumpAndSettle();

      expect(find.byType(PersonScreen), findsOneWidget);
      expect(find.text("Confirm it's really Prashant"),
          confirmPeopleEnabled ? findsWidgets : findsNothing);
      expect(find.text('Private notes'),
          privateNotesEnabled ? findsOneWidget : findsNothing);
      expect(find.text('Shared with Prashant'), findsOneWidget);
      expect(find.text('Nothing shared with them in this family yet.'),
          findsOneWidget);
      expect(find.text('Remove from People'), findsOneWidget);
    });

    testWidgets('a changed security key still pauses sharing (safeguard)',
        (tester) async {
      final state = _state([])..changedKeys = {'user:u2': 'Prashant Dhonde'};
      await _pump(tester, state, const PeopleScreen());
      expect(find.text('Sharing paused — confirm again'), findsOneWidget);

      await tester.tap(find.text('Prashant Dhonde'));
      await tester.pumpAndSettle();
      expect(find.text('Sharing paused'), findsOneWidget);
      expect(find.text('Confirm again'), findsOneWidget);
    });

    testWidgets('Remove from People asks first, then removes', (tester) async {
      final requests = <http.Request>[];
      final state = _state(requests);
      await _pump(tester, state, const PersonScreen(contactId: 'c1'));

      await tester.ensureVisible(find.text('Remove from People'));
      await tester.tap(find.text('Remove from People'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Prashant Dhonde from People?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(requests.where((r) => r.method == 'DELETE'), isEmpty);

      await tester.tap(find.text('Remove from People'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(
        requests.where((r) => r.method == 'DELETE').single.url.path,
        '/api/v1/families/f1/contacts/c1',
      );
      expect(state.contacts.map((c) => c.id), isNot(contains('c1')));
    });
  });

  group('Family members (ADR-011)', () {
    const parthsRecords = ContactItem(
      id: 'c4',
      email: 'parth@example.com',
      name: 'Parth',
      relation: 'family',
      relationship: 'Son',
      status: 'active',
      userId: 'u4',
      accountPublicKey: 'key4',
      recordsAdded: 3,
    );

    testWidgets('removing a member warns that their records are deleted',
        (tester) async {
      await _pump(tester, _state([], contacts: const [parthsRecords]),
          const PersonScreen(contactId: 'c4'));
      await tester.ensureVisible(find.text('Remove from People'));
      await tester.tap(find.text('Remove from People'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining("Parth's 3 records in this family will be "
            'permanently deleted'),
        findsOneWidget,
      );
    });

    testWidgets("a member sees the family's members but can't manage them",
        (tester) async {
      const owner = ContactItem(
        id: 'member:u1',
        email: 'mahesh@example.com',
        name: 'Mahesh',
        relation: 'family',
        relationship: 'Family owner',
        status: 'active',
        userId: 'u1',
        accountPublicKey: 'key1',
      );
      final state = _state([], contacts: const [owner, _isha], role: 'member');
      await _pump(tester, state, const PeopleScreen());
      expect(find.text('Mahesh'), findsOneWidget);
      expect(find.text('Add'), findsNothing);
      expect(find.text('Trusted contacts'), findsNothing);
      expect(find.textContaining("The family's owner manages this list"),
          findsOneWidget);

      await tester.tap(find.text('Mahesh'));
      await tester.pumpAndSettle();
      expect(find.text('Shared with Mahesh'), findsOneWidget);
      expect(find.text('Remove from People'), findsNothing);
      expect(find.text('Private notes'), findsNothing);
    });

    testWidgets("a member's share sheet has no Add a person", (tester) async {
      final state = _state([], contacts: const [_isha], role: 'member');
      await _pump(
        tester,
        state,
        Scaffold(body: SharedWithBar(record: _record())),
      );
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
      expect(find.text('Isha · Spouse'), findsOneWidget);
      expect(find.text('Add a person'), findsNothing);
    });
  });

  group('Share sheet', () {
    Future<void> openShare(WidgetTester tester, AppState state,
        {bool withDetails = true}) async {
      await _pump(
        tester,
        state,
        Scaffold(
          body: SharedWithBar(record: _record(withDetails: withDetails)),
        ),
      );
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
    }

    testWidgets('several people can be ticked', (tester) async {
      await openShare(tester, _state([]));
      expect(find.text('Choose who to share with'), findsOneWidget);

      await tester.tap(find.text('Prashant Dhonde · Sibling'));
      await tester.tap(find.text('Isha · Spouse'));
      await tester.pump();
      expect(find.text('Share with 2 people'), findsOneWidget);
      // Someone not on Tijori yet can't be ticked.
      final pending = tester.widget<CheckboxListTile>(
          find.widgetWithText(CheckboxListTile, 'Meera · Lawyer'));
      expect(pending.onChanged, isNull);
    });

    testWidgets('every detail is shared: no detail choice and no end date',
        (tester) async {
      await openShare(tester, _state([]));
      // The detail is listed, not offered as a tick box.
      expect(find.byKey(const ValueKey('share-detail-Address')),
          findsOneWidget);
      expect(find.widgetWithText(CheckboxListTile, 'Address'), findsNothing);
      // The only tick boxes are the people.
      expect(find.byType(CheckboxListTile), findsNWidgets(3));
      // No end date to set.
      expect(find.text('No end date'), findsNothing);
      expect(find.byIcon(Icons.timer_outlined), findsNothing);
    });

    testWidgets('a person can be added from here, already with people listed',
        (tester) async {
      final requests = <http.Request>[];
      final state = _state(requests);
      await openShare(tester, state);

      expect(find.text('Add a person'), findsOneWidget);
      await tester.ensureVisible(find.text('Add a person'));
      await tester.tap(find.text('Add a person'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Name'), 'Rohan');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Email'), 'rohan@example.com');
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      expect(requests.where((r) => r.method == 'POST'), hasLength(1));
      // Back in the share sheet, the new person is already ticked.
      final rohan = tester.widget<CheckboxListTile>(
          find.widgetWithText(CheckboxListTile, 'Rohan'));
      expect(rohan.value, isTrue);
      expect(find.text('Share'), findsWidgets);
    });

    testWidgets('no details yet: says why, and offers to add them',
        (tester) async {
      await openShare(tester, _state([]), withDetails: false);
      expect(find.textContaining('Add details to this record first'),
          findsOneWidget);
      expect(
          find.widgetWithText(OutlinedButton, 'Add details'), findsOneWidget);
      final share = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Share'));
      expect(share.onPressed, isNull);
    });

    testWidgets('with nobody added yet, Add a person is offered',
        (tester) async {
      await openShare(tester, _state([], contacts: const []));
      expect(find.textContaining('You can only share with people you have'),
          findsOneWidget);
      expect(find.text('Add a person'), findsOneWidget);
    });
  });
}
