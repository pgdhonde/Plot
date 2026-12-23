// After adding a record: "Share with your family?" (family members only,
// nobody ticked, add members, Not now, Don't ask me again).
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/attachment_models.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/share_models.dart';
import 'package:tijori/screens/more_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/share_widgets.dart';

ContactItem _person(String id, String name, String relation,
        {String relationship = '', String status = 'active'}) =>
    ContactItem(
      id: id,
      email: '${name.toLowerCase()}@example.com',
      name: name,
      relation: relation,
      relationship: relationship,
      status: status,
    );

Record _record({bool withDetails = true}) => Record(
      id: 'r1',
      familyId: 'f1',
      category: 'bank',
      subtype: '',
      title: 'HDFC Savings',
      ownerUserId: 'u1',
      fields: [
        if (withDetails)
          EncryptedField(
              fieldKey: 'Account number',
              ciphertext: '',
              nonce: '',
              wrappedDek: '',
              keyVersion: 2),
      ],
    );

class _State extends AppState {
  _State()
      : super(
          api: ApiClient(
            baseUrl: 'http://test',
            client: MockClient((_) async => http.Response('[]', 200)),
          ),
          crypto: CryptoService(),
          store: SecureStore(),
        );

  int shares = 0;

  @override
  Future<List<AttachmentItem>> loadAttachments(String recordId,
          {Record? record}) async =>
      const [];

  @override
  Future<ShareGrantItem> shareRecord({
    required Record record,
    required String email,
    required List<String> fieldKeys,
    DateTime? expiresAt,
    String purpose = '',
    List<AttachmentItem>? files,
  }) async {
    shares++;
    throw StateError('not in this test');
  }
}

_State _owner(List<ContactItem> people) => _State()
  ..activeFamily = Family(id: 'f1', name: 'Sharma', region: 'IN', role: 'owner')
  ..contacts = people;

Future<void> _pump(WidgetTester tester, _State state, Record record) async {
  tester.view.physicalSize = const Size(500, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => offerShareAfterAdd(context, record),
            child: const Text('saved'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('saved'));
  await tester.pumpAndSettle();
}

final _title = find.text('Share "HDFC Savings" with your family?');

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('family members only, nobody ticked, add more members',
      (tester) async {
    final state = _owner([
      _person('c1', 'Neha', 'family', relationship: 'Spouse'),
      _person('c2', 'Ravi', 'family', relationship: 'Son'),
      _person('c3', 'Asha', 'family', status: 'pending'),
      _person('c4', 'Mehta', 'trusted', relationship: 'Lawyer'),
    ]);
    await _pump(tester, state, _record());
    expect(_title, findsOneWidget);
    expect(find.text('Only you can see it until you share it.'), findsOneWidget);
    expect(find.text('Neha · Spouse'), findsOneWidget);
    expect(find.text('Ravi · Son'), findsOneWidget);
    expect(find.text('Asha'), findsOneWidget);
    expect(find.textContaining('Not on Tijori yet'), findsOneWidget);
    // Trusted contacts stay on the record's Share button.
    expect(find.textContaining('Mehta'), findsNothing);
    final boxes = tester.widgetList<CheckboxListTile>(find.byWidgetPredicate(
        (w) => w is CheckboxListTile && w.key != const ValueKey('share-dont-ask')));
    expect(boxes.length, 3);
    expect(boxes.every((b) => b.value == false), isTrue);
    expect(find.text('Add more members'), findsOneWidget);
    // Share can't be pressed until someone is ticked.
    final share = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Share'));
    expect(share.onPressed, isNull);
  });

  testWidgets('no family members yet: offers to add one', (tester) async {
    final state = _owner([_person('c4', 'Mehta', 'trusted')]);
    await _pump(tester, state, _record());
    expect(find.textContaining("haven't added any family members"), findsOneWidget);
    expect(find.text('Add a family member'), findsOneWidget);
  });

  testWidgets('a member can\'t add people and is told who can',
      (tester) async {
    final state = _State()
      ..activeFamily =
          Family(id: 'f1', name: 'Sharma', region: 'IN', role: 'member')
      ..contacts = [
        _person('member:u0', 'Prashant', 'family', relationship: 'Family owner'),
      ];
    await _pump(tester, state, _record());
    expect(find.byKey(const ValueKey('share-add-person')), findsNothing);
    expect(find.text('Ask Prashant to add more people.'), findsOneWidget);
  });

  testWidgets('Not now shares nothing and asks again next time',
      (tester) async {
    final state = _owner([_person('c1', 'Neha', 'family')]);
    await _pump(tester, state, _record());
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(_title, findsNothing);
    expect(state.shares, 0);
    expect(await state.askShareAfterAdd(), isTrue);
  });

  testWidgets("Don't ask me again stops the offer", (tester) async {
    final state = _owner([_person('c1', 'Neha', 'family')]);
    await _pump(tester, state, _record());
    await tester.tap(find.text("Don't ask me after adding a record"));
    await tester.pump();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(await state.askShareAfterAdd(), isFalse);
    await tester.tap(find.text('saved'));
    await tester.pumpAndSettle();
    expect(_title, findsNothing);
  });

  testWidgets('a record with no details yet is not offered', (tester) async {
    final state = _owner([_person('c1', 'Neha', 'family')]);
    await _pump(tester, state, _record(withDetails: false));
    expect(_title, findsNothing);
  });

  testWidgets('Account switch turns the offer back on', (tester) async {
    final state = _owner(const []);
    await state.setAskShareAfterAdd(false);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: const Scaffold(body: AskShareAfterAddSwitch()),
      ),
    ));
    await tester.pumpAndSettle();
    final key = find.byKey(const ValueKey('ask-share-after-add'));
    expect(tester.widget<SwitchListTile>(key).value, isFalse);
    await tester.tap(key);
    await tester.pumpAndSettle();
    expect(await state.askShareAfterAdd(), isTrue);
  });
}
