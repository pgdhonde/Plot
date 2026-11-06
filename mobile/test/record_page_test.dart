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

Record _record(Map<String, String> values, {String title = 'Worli flat'}) =>
    Record(
      id: 'p1',
      familyId: 'f1',
      category: 'property',
      subtype: 'Apartment',
      title: title,
      ownerUserId: 'u1',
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
    {String title = 'Worli flat'}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final record = _record(values, title: title);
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

  testWidgets('tabs switch between Kya Hai and Share; no Readiness tab',
      (tester) async {
    await _pump(tester, {'Address / location': 'Flat 1203, Worli'});
    expect(find.text('Kaun Karega'), findsNothing); // renamed to Share
    expect(find.text('Who can see this'), findsNothing);
    await tester.ensureVisible(find.text('Share').last);
    await tester.tap(find.text('Share').last);
    await tester.pumpAndSettle();
    expect(find.text('Who can see this'), findsOneWidget);
    // The Readiness tab, its summary box and its ribbon are gone.
    expect(find.text('★ Readiness'), findsNothing);
    expect(find.text('Readiness'), findsNothing);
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
}
