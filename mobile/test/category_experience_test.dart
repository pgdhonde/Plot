import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/money.dart';
import 'package:tijori/core/readiness.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/category_experience.dart';

Category _cat(String id, List<String> fields) => Category(
      id: id,
      name: id,
      icon: 'doc',
      pillar: 'p',
      types: const [],
      fields: fields,
      actions: const [],
      related: const [],
    );

Record _record(String category, Map<String, String> values,
        {String title = ''}) =>
    Record(
      id: 'r1',
      familyId: 'f1',
      category: category,
      subtype: '',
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

/// Pumps one category page; returns what it asked to save.
Future<List<Map<String, String>>> _pump(
  WidgetTester tester,
  Category category,
  Map<String, String> values, {
  String title = '',
  List<ContactItem> contacts = const [],
}) async {
  tester.view.physicalSize = const Size(1080, 9000);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final saved = <Map<String, String>>[];
  final record = _record(category.id, values, title: title);
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('[]', 200)),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..records = [record]
    ..contacts = contacts;
  final readiness = ReadinessEngine(
          categories: [category], records: [record], links: const [])
      .forRecord(record);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: CategoryExperience(
            record: record,
            values: values,
            readiness: readiness,
            onSave: (changed) async => saved.add(changed),
            onGo: (_) {},
          ),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return saved;
}

void main() {
  group('amounts', () {
    test('read the way people type them', () {
      expect(parseRupees('38,20,000'), 3820000);
      expect(parseRupees('₹ 85 lakh'), 8500000);
      expect(parseRupees('85L'), 8500000);
      expect(parseRupees('1.2 Cr'), 12000000);
      expect(parseRupees('30000'), 30000);
      expect(parseRupees('Rs. 1,540.50'), 1540.5);
      expect(parseRupees('not sure'), isNull);
      expect(parseRupees(null), isNull);
    });

    test('shown short, Indian style', () {
      expect(formatRupeesShort(8500000), '₹85L');
      expect(formatRupeesShort(1275000), '₹12.75L');
      expect(formatRupeesShort(12500000), '₹1.25Cr');
      expect(formatRupeesShort(30000), '₹30,000');
      expect(formatRupeesShort(-250000), '-₹2.5L');
      expect(groupIndian(3820000), '38,20,000');
    });

    test('rent, sell and need-cash figures', () {
      const f = PropertyFigures(
          value: 8500000, loan: 1275000, monthlyRent: 30000, cashNeeded: 500000);
      expect(f.yearlyCosts, 127500);
      expect(f.netYearlyRent, 360000 - 127500);
      expect(f.equity, 7225000);
      expect(f.describe(PropertyScenario.sell).$2, '₹72.25L');
      expect(f.describe(PropertyScenario.cash).$3, contains('enough equity'));
    });
  });

  testWidgets('property: metrics, noticed, explorer, decision, paperwork',
      (tester) async {
    final saved = await _pump(
      tester,
      _cat('property', ['Address / location', 'Estimated value']),
      {
        'Address / location': 'Flat 12, Wakad, Pune',
        'Estimated value': '85 lakh',
        'Expected monthly rent': '30,000',
        'Purchase price': '40 lakh',
        'Acquisition date': '2009',
        'Papers verified': 'Sale deed, Index II',
      },
    );

    expect(find.text('More than a property record.'), findsOneWidget);
    expect(find.text('Pune'), findsOneWidget);
    expect(find.text('₹85L'), findsOneWidget);
    expect(find.text('None linked'), findsOneWidget);
    expect(find.text('Rent versus sell is worth exploring'), findsOneWidget);
    expect(find.text('4 papers not yet verified'), findsOneWidget);
    expect(find.text('2 / 6'), findsOneWidget);
    // Timeline: growth since purchase.
    expect(find.textContaining('113% since purchase'), findsOneWidget);

    // Rent is the default: 3.6L rent less 1.275L costs.
    expect(find.text('₹2.33L'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sell'));
    await tester.pump();
    expect(find.text('₹85L'), findsWidgets); // no loan entered yet
    await tester.enterText(
        find.widgetWithText(TextField, 'Loan due (₹ lakh)'), '12.75');
    await tester.pump();
    expect(find.text('₹72.25L'), findsOneWidget);

    await tester.tap(find.text('Save this decision'));
    await tester.pump();
    expect(saved.last['Family decision'], startsWith('Sell (equity about ₹72.25L)'));
    expect(saved.last['Expected monthly rent'], '30,000');

    // Ticking a paper saves the whole list, in checklist order.
    await tester.tap(find.text('Nomination'));
    await tester.pump();
    expect(saved.last, {'Papers verified': 'Sale deed, Index II, Nomination'});
  });

  testWidgets('pets: warm tone, backup caregiver, routine, memories',
      (tester) async {
    final saved = await _pump(
      tester,
      _cat('pets', ['Pet name', 'Backup caregiver']),
      {
        'Pet name': 'Bruno',
        'Breed / species': 'Golden Retriever',
        'Favourite things': 'his blue ball',
        'Veterinarian': 'Dr. Meera',
      },
      contacts: [
        const ContactItem(
            id: 'c1',
            email: 'rohan@example.com',
            name: 'Rohan',
            relation: 'family',
            relationship: 'Brother',
            status: 'active'),
      ],
    );

    expect(find.text("Bruno isn't a record.\nBruno is family."), findsOneWidget);
    expect(find.textContaining('Loves his blue ball'), findsOneWidget);
    expect(find.text('Missing'), findsOneWidget);
    expect(find.text('No backup caregiver yet'), findsOneWidget);
    expect(find.textContaining('Vet: Dr. Meera'), findsOneWidget);

    // Choose a caregiver from the family's people.
    await tester.tap(find.text('Choose caregiver'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, 'Rohan'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved.last, {'Backup caregiver': 'Rohan'});

    await tester.tap(find.text('Save a memory'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'First day home');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved.last['Memories'], endsWith('— First day home'));
  });

  testWidgets('investments: gain, nominee gap, goal, nomination checks, cash',
      (tester) async {
    final saved = await _pump(
      tester,
      _cat('investments', ['Current value', 'Nominee']),
      {
        'Current value': '12,40,000',
        'Invested amount': '10 lakh',
        'Use of money': "Riya's education",
        'Goal target amount': '20 lakh',
      },
    );

    expect(find.text('This one is for: Riya\'s education.'), findsOneWidget);
    expect(find.text('₹2.4L'), findsOneWidget);
    expect(find.text('+24.0% on invested'), findsOneWidget);
    expect(find.text('No nominee recorded'), findsOneWidget);
    expect(find.text('₹12.4L of ₹20L · 62%'), findsOneWidget);

    await tester.tap(find.text('Nominee matches the will'));
    await tester.pump();
    expect(saved.last, {'Nominations verified': 'Nominee matches the will'});

    // ₹1 lakh needed of ₹12.4L.
    expect(find.text('LEFT INVESTED'), findsOneWidget);
    expect(find.text('₹11.4L'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Amount needed (₹ lakh)'), '15');
    await tester.pump();
    expect(find.text('SHORT BY'), findsOneWidget);
    expect(find.text('₹2.6L'), findsOneWidget);
  });

  test('only the three categories have a page', () {
    expect(CategoryExperience.supports('property'), isTrue);
    expect(CategoryExperience.supports('pets'), isTrue);
    expect(CategoryExperience.supports('investments'), isTrue);
    expect(CategoryExperience.supports('loans'), isFalse);
  });
}
