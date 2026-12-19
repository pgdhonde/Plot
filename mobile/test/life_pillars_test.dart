import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/life_pillars.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/category_detail_screen.dart';
import 'package:tijori/screens/record_detail_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/life_pillars_section.dart';

/// The server's category ids (backend/app/services/categories.py).
const _serverCategories = [
  'property',
  'insurance',
  'vehicles',
  'investments',
  'bank',
  'savings',
  'loans',
  'crypto',
  'jewellery',
  'collectibles',
  'companies',
  'legal',
  'evidence',
  'wills',
  'contacts',
  'relatives',
  'friends',
  'caution',
  'providers',
  'health',
  'history',
  'emergency',
  'pets',
  'secrets',
  'digital',
  'recipes',
  'tax',
  'ids',
  'vault',
  'education',
  'career',
  'utilities',
  'traditions',
  'memories',
];

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: 'bank',
      pillar: 'p',
      types: const ['Savings', 'Current'],
      fields: const ['Bank'],
      actions: const [],
      related: const [],
    );

Record _rec(String id, String category, String title) => Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: 'Savings',
      title: title,
      ownerUserId: 'u1',
      fields: const [],
    );

AppState _state() => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('[]', 200)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..displayName = 'Pournima Dhonde'
      ..activeFamily =
          Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')
      ..categories = [
        _cat('bank', 'Bank accounts'),
        _cat('savings', 'Savings & deposits'),
        _cat('loans', 'Loans & liabilities'),
        _cat('property', 'Properties'),
      ]
      ..records = [
        _rec('b1', 'bank', 'HDFC savings'),
        _rec('b2', 'bank', 'SBI joint account'),
        _rec('p1', 'property', 'Pune flat'),
      ]
      ..activities = [
        ActivityItem(
          id: 'a1',
          recordId: 'b1',
          kind: 'Task',
          priority: 'High',
          due: DateTime.now().add(const Duration(days: 3)),
          status: 'Open',
          title: 'Update nominee',
          notes: '',
          readable: true,
          assigneeName: 'Parth',
        ),
      ];

Future<void> _pump(WidgetTester tester, AppState state, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: child),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('every server category sits in exactly one pillar', () {
    expect(lifePillars, hasLength(8));
    final placed = [for (final p in lifePillars) ...p.categoryIds];
    expect(placed.toSet(), hasLength(placed.length), reason: 'no repeats');
    expect(placed.toSet(), _serverCategories.toSet());
  });

  test('amounts are shown the Indian way', () {
    expect(formatAmount('1800000'), '₹18.0L');
    expect(formatAmount('₹ 1,25,00,000'), '₹1.25Cr');
    expect(formatAmount('45000'), '₹45,000');
    expect(formatAmount('950'), '₹950');
    expect(formatAmount('About 2 lakh'), 'About 2 lakh');
    expect(formatAmount(''), isNull);
    expect(formatAmount(AppState.unreadableValue), isNull);
  });

  testWidgets('a pillar opens to its categories, a category to its records',
      (tester) async {
    await _pump(
      tester,
      _state(),
      const Scaffold(body: SingleChildScrollView(child: LifePillarsSection())),
    );

    expect(find.text('Your 8 pillars of family life'), findsOneWidget);
    expect(find.text('Finances'), findsOneWidget);
    expect(find.text('Business & Work'), findsOneWidget);
    expect(find.text('Bank accounts'), findsNothing); // closed

    await tester.tap(find.text('Finances'));
    await tester.pumpAndSettle();
    expect(find.text('Bank accounts'), findsOneWidget);
    // Hidden while its switches are off (ADR-014).
    expect(find.text('Savings & deposits'),
        hiddenCategoryIds.contains('savings') ? findsNothing : findsOneWidget);
    expect(find.text('Loans & liabilities'), findsOneWidget);
    expect(find.text('Properties'), findsNothing); // another pillar
    expect(find.text('2 records'), findsOneWidget);
    expect(find.text('2 records in this pillar'), findsOneWidget);

    await tester.tap(find.text('Bank accounts'));
    await tester.pumpAndSettle();
    expect(find.byType(CategoryDetailScreen), findsOneWidget);
    expect(find.text('HDFC savings'), findsOneWidget);
    expect(find.text('SBI joint account'), findsOneWidget);
  });

  test('a hidden category still names and opens its existing records', () {
    final state = _state();
    expect(state.categories.map((c) => c.id), contains('savings'));
    expect(state.visibleCategories.map((c) => c.id).contains('savings'),
        !hiddenCategoryIds.contains('savings'));
    expect(state.categoryName('savings'), 'Savings & deposits');
  });

  testWidgets('inventory: next step, who does it, search and details',
      (tester) async {
    await _pump(
      tester,
      _state(),
      CategoryDetailScreen(category: _cat('bank', 'Bank accounts')),
    );

    expect(find.text('2 records'), findsOneWidget);
    // The group over the name, as in the header.
    expect(find.text('FINANCES'), findsOneWidget);
    // Whose it is, the kind, and the one thing to know.
    expect(find.text('Pournima'), findsNWidgets(2));
    expect(find.text('Savings'), findsNWidgets(2));
    expect(find.text('1 open task'), findsOneWidget);
    // No documents on SBI (the server says none): it says so.
    expect(find.text('Documents missing'), findsOneWidget);
    if (!readinessEnabled) expect(find.textContaining('%'), findsNothing);

    // Search opens from the header.
    await tester.tap(find.byKey(const Key('category-search-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'sbi');
    await tester.pump();
    expect(find.text('HDFC savings'), findsNothing);
    expect(find.text('SBI joint account'), findsOneWidget);
    expect(find.text('1 of 2 records'), findsOneWidget);

    await tester.tap(find.byTooltip('Close search'));
    await tester.pump();
    expect(find.text('HDFC savings'), findsOneWidget);

    // The whole card opens the record.
    await tester.tap(find.byKey(const ValueKey('record-card-b1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RecordDetailScreen), findsOneWidget);
  });
}
