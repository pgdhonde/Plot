import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/living_map_layout.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/screens/living_map_screen.dart';
import 'package:tijori/screens/record_detail_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: 'home',
      pillar: 'p',
      types: const ['A'],
      fields: const ['F'],
      actions: const [],
      related: const [],
    );

Record _rec(String id, String category, String title,
        {String owner = 'u1', String ownerName = ''}) =>
    Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: 'Flat',
      title: title,
      ownerUserId: owner,
      ownerName: ownerName,
      fields: const [],
    );

AppState _state({int properties = 2}) {
  final family = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner');
  return AppState(
    api: ApiClient(baseUrl: 'http://test'),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..userId = 'u1'
    ..displayName = 'Pournima'
    ..families = [family]
    ..activeFamily = family
    ..categories = [
      _cat('bank', 'Bank accounts'),
      _cat('savings', 'Savings & deposits'),
      _cat('property', 'Properties'),
      _cat('vehicles', 'Vehicles'),
      _cat('insurance', 'Insurance'),
      _cat('health', 'Health records'),
    ]
    ..records = [
      for (var i = 0; i < properties; i++) _rec('p$i', 'property', 'Flat $i'),
      _rec('b1', 'bank', 'HDFC savings'),
    ]
    ..sharedInFamily = [
      _rec('h1', 'health', 'Aai reports', owner: 'u2', ownerName: 'Asha'),
    ]
    ..activities = [
      ActivityItem(
        id: 'a1',
        recordId: 'p0',
        kind: 'Task',
        priority: 'High',
        due: DateTime.now().subtract(const Duration(days: 2)),
        status: 'Open',
        title: 'Pay property tax',
        notes: '',
        readable: true,
        assigneeName: 'Parth',
      ),
    ];
}

Future<void> _pump(WidgetTester tester, Widget home, AppState state) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f.first, warnIfMissed: false);
  await tester.pumpAndSettle();
}

void main() {
  group('layout', () {
    test('home: every pillar, its categories, no overlapping cards', () {
      final data = buildLivingData(_state());
      for (final tall in [true, false]) {
        final l = layoutLiving(data, const LivingTarget.home(), tall: tall);
        final pillars = l.nodes.where((n) => n.circle).toList();
        expect(pillars.map((n) => n.title),
            containsAll(['Finances', 'Property & Assets']));
        final leaves = l.nodes.where((n) => !n.circle).toList();
        expect(leaves.map((n) => n.title), contains('Properties'));
        // Cards in the same column never overlap.
        for (final a in leaves) {
          for (final b in leaves) {
            if (identical(a, b) || a.at.dx != b.at.dx) continue;
            expect(
                (a.at.dy - b.at.dy).abs(), greaterThanOrEqualTo(a.size.height),
                reason: '${a.title} / ${b.title}');
          }
        }
        expect(l.centreTitle, 'Dhonde family');
      }
    });

    test('a category shows an overdue task; an empty one offers to add', () {
      final data = buildLivingData(_state());
      final l =
          layoutLiving(data, const LivingTarget.pillar('property'), tall: true);
      final props = l.nodes.firstWhere((n) => n.title == 'Properties');
      expect(props.badge, 'Overdue');
      final add = l.nodes.firstWhere((n) => n.title == '+ Add a record');
      expect(add.action, LivingAction.addRecord);
      expect(add.categoryId, 'vehicles');
    });

    test('a pillar shows five records per category, then "+N more"', () {
      final data = buildLivingData(_state(properties: 8));
      final l = layoutLiving(data, const LivingTarget.pillar('property'),
          tall: false);
      expect(l.nodes.where((n) => n.title.startsWith('Flat ')), hasLength(4));
      expect(l.nodes.map((n) => n.title), contains('+4 more'));
      // Exactly five: all shown, no "more".
      final five = layoutLiving(buildLivingData(_state(properties: 5)),
          const LivingTarget.pillar('property'),
          tall: false);
      expect(
          five.nodes.where((n) => n.title.startsWith('Flat ')), hasLength(5));
      expect(five.nodes.where((n) => n.title.endsWith(' more')), isEmpty);
    });

    test('a record shows who and when, never amounts or numbers', () {
      final state = _state();
      final data = buildLivingData(state, values: {
        'p0': {
          'Nominee': 'Asha',
          'Estimated value': '₹85,00,000',
          'Property tax account number': 'MCGM-77812345',
        },
      });
      final l = layoutLiving(data, const LivingTarget.record('p0'), tall: true);
      final facts = {for (final n in l.nodes) n.title: n.subtitle};
      expect(facts['Nominee'], 'Asha');
      expect(facts['Next task'], 'Pay property tax');
      expect(facts['Who does it'], 'Parth');
      expect(facts['Added by'], 'You');
      final everything = l.nodes.map((n) => '${n.title} ${n.subtitle}').join();
      expect(everything, isNot(contains('85,00,000')));
      expect(everything, isNot(contains('MCGM')));
      expect(l.nodes.last.action, LivingAction.openRecord);
    });

    test('no card covers the centre circle, at any level or shape', () {
      final data = buildLivingData(_state(properties: 7));
      for (final target in const [
        LivingTarget.home(),
        LivingTarget.pillar('property'),
        LivingTarget.pillar('finances'),
        LivingTarget.category('property'),
        LivingTarget.category('vehicles'),
        LivingTarget.record('p0'),
      ]) {
        for (final tall in [true, false]) {
          final l = layoutLiving(data, target, tall: tall);
          for (final n in l.nodes) {
            // Nearest point of the card to the centre.
            final dx = math.max(0.0, n.at.dx.abs() - n.size.width / 2);
            final dy = math.max(0.0, n.at.dy.abs() - n.size.height / 2);
            expect(math.sqrt(dx * dx + dy * dy), greaterThan(98),
                reason: '${n.title} at ${target.level} (tall: $tall)');
          }
        }
      }
    });

    test('member filter and search narrow the records', () {
      final state = _state();
      expect(buildLivingData(state, member: 'u2').total, 1);
      expect(buildLivingData(state, query: 'hdfc').total, 1);
      expect(buildLivingData(state).total, 4);
    });
  });

  testWidgets('Home shows the living map; a pillar opens it there',
      skip: !livingFamilyMapEnabled, (tester) async {
    await _pump(tester, const Scaffold(body: DashboardScreen()), _state());
    expect(find.byType(LivingMapPreview), findsOneWidget);
    await tester.ensureVisible(find.byType(LivingMapPreview));
    await _tap(tester, find.text('Property & Assets'));
    expect(find.byType(LivingMapScreen), findsOneWidget);
    expect(find.text('Properties'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drill down to a record, open it, and come back', (tester) async {
    await _pump(tester, const LivingMapScreen(), _state());
    expect(find.text('Dhonde family'), findsWidgets);

    await _tap(tester, find.text('Property & Assets'));
    await _tap(tester, find.text('Properties').first);
    expect(find.text('Flat 0'), findsWidgets);

    await _tap(tester, find.text('Flat 0'));
    expect(find.text('Next task'), findsWidgets);
    expect(find.text('Pay property tax'), findsWidgets);

    await _tap(tester, find.text('Open record'));
    expect(find.byType(RecordDetailScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(RecordDetailScreen))).pop();
    await tester.pumpAndSettle();

    // Back steps up one level at a time.
    await _tap(tester, find.text('Back'));
    expect(find.text('Next task'), findsNothing);
    expect(find.text('Flat 0'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category chips, details panel and zoom presets', (tester) async {
    await _pump(tester, const LivingMapScreen(), _state());
    final chip = find.text('Health records · 1');
    final strip = find.descendant(
      of: find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(chip, 150, scrollable: strip.first);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.text('Aai reports'), findsWidgets);

    await _tap(tester, find.text('Explore details'));
    expect(find.text('Add Health records record'), findsOneWidget);
    await _tap(tester, find.byTooltip('Close details'));

    await _tap(tester, find.text('2×'));
    await _tap(tester, find.byTooltip('Fit the map'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the member filter shows only their records', (tester) async {
    await _pump(tester, const LivingMapScreen(), _state());
    await _tap(tester, find.byTooltip('Filter by member'));
    await _tap(tester, find.text('Asha').last);
    expect(find.text('1 records · 8 pillars'), findsNothing);
    expect(find.textContaining('1 record'), findsWidgets);
  });
}
