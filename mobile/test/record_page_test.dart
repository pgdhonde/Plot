import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/app_lock.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/record_detail_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/record_form.dart';

Record _record(Map<String, String> values,
        {String title = 'Worli flat', String owner = 'u1'}) =>
    Record(
      id: 'p1',
      familyId: 'f1',
      category: 'property',
      subtype: 'Apartment',
      title: title,
      ownerUserId: owner,
      ownerName: owner == 'u1' ? '' : 'Asha',
      fields: [
        for (final k in values.keys)
          EncryptedField(
              fieldKey: k,
              ciphertext: '',
              nonce: '',
              wrappedDek: '',
              keyVersion: 1),
      ],
    );

Future<void> _pump(WidgetTester tester, Map<String, String> values,
    {String title = 'Worli flat', String owner = 'u1'}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final record = _record(values, title: title, owner: owner);
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('[]', 200)),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..userId = 'u1'
    // The password check before showing hidden numbers is tested in
    // lock_screen_test.dart.
    ..passwordChecks = const PasswordChecks(askBeforeReveal: false)
    ..records = [record];
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: RecordDetailScreen(record: record, preloadedValues: values),
    ),
  ));
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  test('identifiers are hidden; ordinary words are not', () {
    expect(isSensitiveField('Masked account number'), isTrue);
    expect(isSensitiveField('PAN (masked)'), isTrue);
    expect(isSensitiveField('Policy reference'), isTrue);
    expect(isSensitiveField('Company'), isFalse); // "pan" inside a word
    expect(isSensitiveField('Phone'), isFalse);
    expect(isSensitiveField('IFSC'), isFalse);
    expect(maskValue('MCGM-77812345'), '•••• 2345');
    expect(maskValue('123'), '••••');
  });

  testWidgets('record page: hero, steps to complete, hidden numbers',
      (tester) async {
    await _pump(tester, {
      'Address / location': 'Flat 1203, Worli',
      'Property tax account number': 'MCGM-77812345',
    });

    expect(find.text('Worli flat'), findsWidgets);
    expect(find.text('WHAT YOU BUILD'), findsOneWidget);
    // Properties have their own page: its "Tijori noticed" card lists what
    // is missing (other categories keep the "steps to complete" card).
    expect(find.text('More than a property record.'), findsOneWidget);
    expect(find.text('Home insurance not connected'), findsOneWidget);

    // The account number is hidden until the eye is tapped.
    await tester.dragUntilVisible(find.text('•••• 2345'),
        find.byType(CustomScrollView), const Offset(0, -200));
    expect(find.text('MCGM-77812345'), findsNothing);
    await tester.ensureVisible(find.byTooltip('Show'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show'));
    await tester.pump();
    Finder shown(String text) => find.byWidgetPredicate(
        (w) => w is SelectableText && w.data == text);
    expect(shown('MCGM-77812345'), findsOneWidget);
    expect(find.text('•••• 2345'), findsNothing);
    expect(shown('Flat 1203, Worli'), findsOneWidget);
  });

  testWidgets('four question cards; Share and Documents buttons; no Readiness',
      (tester) async {
    await _pump(tester, {'Address / location': 'Flat 1203, Worli'});
    expect(find.text('THE TIJORI FRAMEWORK'), findsOneWidget);
    for (final q in ['Kya Hai', 'Kya Karna Hai', 'Kaun Karega', 'Kab']) {
      expect(find.text(q), findsWidgets);
    }
    expect(find.text('Who can see this'), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('open-share')));
    await tester.tap(find.byKey(const ValueKey('open-share')));
    await tester.pumpAndSettle();
    expect(find.text('Who can see this'), findsOneWidget);
    // Kaun Karega: the people responsible for its tasks.
    await tester.ensureVisible(find.byKey(const ValueKey('question-people')));
    await tester.tap(find.byKey(const ValueKey('question-people')));
    await tester.pumpAndSettle();
    expect(find.text('Family owners & trusted support'), findsOneWidget);
    // Kab: tasks by date.
    await tester.ensureVisible(find.byKey(const ValueKey('question-when')));
    await tester.tap(find.byKey(const ValueKey('question-when')));
    await tester.pumpAndSettle();
    expect(find.text('Coming up'), findsOneWidget);
    // Kya Karna Hai: no Guided plans on the record page.
    await tester.ensureVisible(find.byKey(const ValueKey('question-todo')));
    await tester.tap(find.byKey(const ValueKey('question-todo')));
    await tester.pumpAndSettle();
    expect(find.text('Guided plans'), findsNothing);
    // The readiness ring, tab, summary box and ribbon are gone.
    expect(find.text('★ Readiness'), findsNothing);
    expect(find.text('Readiness'), findsNothing);
    expect(find.text('READINESS'), findsNothing);
    expect(find.textContaining('Legacy readiness'), findsNothing);
  });

  testWidgets('details show the category and type; unnamed records use '
      'the type as their title', (tester) async {
    await _pump(tester, {'Address / location': 'Flat 1203, Worli'}, title: '');
    expect(find.text('Apartment'), findsWidgets); // title and hero chip
    // Details are on the first tab, Kya Hai.
    Finder row(String text) => find.byWidgetPredicate(
        (w) => w is SelectableText && w.data == text);
    expect(row('Apartment'), findsOneWidget); // the Type row
    expect(row('Property'), findsOneWidget); // category, readable
  });

  testWidgets("someone else's record: only their shared files, view only",
      (tester) async {
    Future<void> documents() async {
      await tester.ensureVisible(find.byKey(const ValueKey('open-documents')));
      await tester.tap(find.byKey(const ValueKey('open-documents')));
      await tester.pump(const Duration(seconds: 1));
    }

    await _pump(tester, {'Address / location': 'Flat 1203, Worli'},
        owner: 'u2');
    await documents();
    expect(find.text('Shared files'), findsOneWidget);
    expect(find.text('View only, inside Tijori.'), findsOneWidget);
    await tester.scrollUntilVisible(
        find.textContaining('No files on this record were shared'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('No files on this record were shared'),
        findsOneWidget);
    expect(find.text('Attach'), findsNothing);
    expect(find.byTooltip('Record a voice note'), findsNothing);
  });

  testWidgets('my own record still lets me attach files', (tester) async {
    await _pump(tester, {'Address / location': 'Flat 1203, Worli'});
    await tester.ensureVisible(find.byKey(const ValueKey('open-documents')));
    await tester.tap(find.byKey(const ValueKey('open-documents')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Attach'), findsOneWidget);
    expect(find.text('Shared files'), findsNothing);
  });
}
