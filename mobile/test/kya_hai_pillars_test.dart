import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/categories_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: 'bank',
      pillar: 'server group',
      types: const ['A'],
      fields: const ['F'],
      actions: const [],
      related: const [],
    );

Record _rec(String id, String category) => Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: 'Record $id',
      ownerUserId: 'u1',
      fields: const [],
    );

void main() {
  testWidgets('pillar chips filter the categories; no stat boxes',
      (tester) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..categories = [
        _cat('bank', 'Bank accounts'),
        _cat('loans', 'Loans & liabilities'),
        _cat('property', 'Properties'),
        _cat('health', 'Health records'),
      ]
      ..records = [
        _rec('b1', 'bank'),
        _rec('b2', 'bank'),
        _rec('p1', 'property')
      ];
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
          theme: TijoriTheme.build(),
          home: const Scaffold(body: CategoriesScreen())),
    ));
    await tester.pumpAndSettle();

    // No readiness anywhere while it is switched off.
    if (!readinessEnabled) {
      expect(find.textContaining('% ready'), findsNothing);
    }
    // The old stat boxes are gone.
    expect(find.text('Categories in use'), findsNothing);
    expect(find.text('Shared with you'), findsNothing);

    // All: one card per pillar, with its categories as tiles.
    expect(find.text('4 categories · 3 records'), findsOneWidget);
    expect(find.byKey(const ValueKey('kya-hai-pillar-finances')),
        findsOneWidget);
    expect(find.text('Finance'), findsOneWidget); // the card's title
    expect(find.text('2 records'), findsOneWidget); // Finance: 2 bank
    expect(find.text('Bank accounts'), findsOneWidget);
    expect(find.text('Properties'), findsOneWidget);
    expect(find.text('Health records'), findsOneWidget);
    expect(find.text('Add record'), findsOneWidget);
    expect(find.text('Search'), findsOneWidget);

    // A pillar: only its categories.
    await tester.tap(find.text('Finances'));
    await tester.pumpAndSettle();
    expect(find.text('2 categories · 2 records'), findsOneWidget);
    expect(find.text('Bank accounts'), findsOneWidget);
    expect(find.text('Loans & liabilities'), findsOneWidget);
    expect(find.text('Properties'), findsNothing);
    expect(find.text('Health records'), findsNothing);

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('Health records'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a card shows two tiles, with "+N more" opening the rest',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..categories = [
        _cat('bank', 'Bank accounts'),
        _cat('crypto', 'Crypto assets'),
        _cat('investments', 'Investments'),
        _cat('loans', 'Loans & liabilities'),
      ]
      ..records = [_rec('l1', 'loans')];
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
          theme: TijoriTheme.build(),
          home: const Scaffold(body: CategoriesScreen())),
    ));
    await tester.pumpAndSettle();

    // The one with a record comes first; two tiles, then "+2 more".
    expect(find.text('Loans & liabilities'), findsOneWidget);
    expect(find.text('Bank accounts'), findsOneWidget);
    expect(find.text('Investments'), findsNothing);
    expect(find.text('+2 more'), findsOneWidget);
    // Phones: no Search / Add record here (the app bar has them).
    expect(find.text('Add record'), findsNothing);

    await tester.tap(find.text('+2 more'));
    await tester.pumpAndSettle();
    expect(find.text('Investments'), findsOneWidget);
    expect(find.text('Crypto assets'), findsOneWidget);
    expect(find.text('+2 more'), findsNothing);

    // The filter button opens a category search.
    await tester.tap(find.byKey(const Key('kya-hai-search-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('kya-hai-search')), 'loan');
    await tester.pumpAndSettle();
    expect(find.text('Loans & liabilities'), findsOneWidget);
    expect(find.text('Bank accounts'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
