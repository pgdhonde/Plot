import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/family_worlds.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/family_universe_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

Record _rec(String id, String category, String title) => Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: title,
      ownerUserId: 'u1',
      fields: const [],
    );

Category _cat(String id) => Category(
      id: id,
      name: id,
      icon: 'home',
      pillar: 'p',
      types: const ['A'],
      fields: const ['F'],
      actions: const [],
      related: const [],
    );

void main() {
  test('six worlds; every category sits in exactly one', () {
    expect(familyWorlds, hasLength(6));
    final all = [for (final w in familyWorlds) ...w.categoryIds];
    expect(all.toSet(), hasLength(all.length));
    expect(worldOf('property')!.name, 'What you build');
    expect(worldOf('tax')!.name, 'What proves it');
    expect(worldOf('health')!.name, 'What protects you');
    expect(worldOf('memories')!.name, 'What lives on');
  });

  testWidgets('worlds → categories → records, and back', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    // Still map, so the screen can settle between taps.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..activeFamily =
          Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')
      ..categories = [_cat('tax'), _cat('legal')]
      ..records = [
        for (var i = 0; i < 10; i++) _rec('t$i', 'tax', 'Tax file $i'),
        _rec('deed', 'legal', 'Sale deed'),
      ];

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: const Scaffold(body: SizedBox()),
      ),
    ));
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute(builder: (_) => const FamilyUniverseScreen()));
    await tester.pumpAndSettle();

    // Level 1: the family and its six worlds.
    expect(find.text('FAMILY CONSTELLATION'), findsOneWidget);
    expect(find.text('Dhonde family'), findsOneWidget);
    expect(find.text('11 records · one shared story'), findsOneWidget);
    for (final w in familyWorlds) {
      expect(find.text(w.name), findsOneWidget);
    }
    expect(find.text('11 records · 5 categories'), findsOneWidget);

    // Level 2: a world's categories.
    await tester.tap(find.text('What proves it'));
    await tester.pumpAndSettle();
    expect(find.text('CATEGORY CONSTELLATION'), findsOneWidget);
    expect(find.text('5 categories'), findsOneWidget);
    expect(find.text('Income tax'), findsOneWidget);
    expect(find.text('10 records'), findsOneWidget);
    expect(find.text('Legal'), findsOneWidget);

    // Level 3: the category's records, eight per page.
    await tester.tap(find.text('Income tax'));
    await tester.pumpAndSettle();
    expect(find.text('RECORD CONSTELLATION'), findsOneWidget);
    expect(find.text('Tax file 0'), findsOneWidget);
    expect(find.text('Tax file 9'), findsNothing);
    expect(find.text('1–8 / 10'), findsOneWidget);
    await tester.tap(find.byTooltip('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Tax file 9'), findsOneWidget);
    expect(find.text('9–10 / 10'), findsOneWidget);
    expect(find.text('Explore records'), findsOneWidget);
    expect(find.text('Category overview'), findsOneWidget);

    // Back goes up one level at a time.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('CATEGORY CONSTELLATION'), findsOneWidget);
    await tester.tap(find.text('All worlds'));
    await tester.pumpAndSettle();
    expect(find.text('FAMILY CONSTELLATION'), findsOneWidget);
  });
}
