import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/learn_tijori.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/screens/family_universe_screen.dart';
import 'package:tijori/screens/learn_tijori_screen.dart';
import 'package:tijori/screens/living_map_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/family_network_map.dart';

AppState _state({String role = 'owner', bool records = true}) {
  final family = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: role);
  return AppState(
    api: ApiClient(baseUrl: 'http://test'),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..userId = 'u1'
    ..displayName = 'Pournima Dhonde'
    ..families = [family]
    ..activeFamily = family
    ..records = [
      if (records)
        Record(
          id: 'a',
          familyId: 'f1',
          category: 'property',
          subtype: '',
          title: 'Pune flat',
          ownerUserId: 'u1',
          fields: const [],
        ),
    ];
}

Future<void> _pump(WidgetTester tester, Widget home, AppState state) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  // Still maps, so the screen can settle.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('ten branches, without the three topics left out', () {
    expect(learnBranches, hasLength(10));
    expect(learnBranches.where((b) => b.left), hasLength(5));
    final titles = [
      for (final b in learnBranches)
        for (final t in b.topics) t.title,
    ];
    expect(titles, isNot(contains('Readiness score')));
    expect(titles, isNot(contains('Dream Labs & life decisions')));
    expect(titles, isNot(contains('Important security limitation')));
    expect(titles, contains('Add first asset card'));
    expect(
        learnBranches.firstWhere((b) => b.id == 'not').countLabel, '10 facts');
  });

  testWidgets('Home: the switch shows the Tijori map and opens it',
      skip: !learnAboutTijoriEnabled, (tester) async {
    await _pump(tester, const Scaffold(body: DashboardScreen()), _state());
    // Your family first.
    expect(
        find.byType(
            livingFamilyMapEnabled ? LivingMapPreview : FamilyNetworkMap),
        findsOneWidget);
    expect(find.byType(LearnMapPreview), findsNothing);

    await tester.tap(find.text('Learn about Tijori'));
    await tester.pumpAndSettle();
    expect(find.byType(FamilyNetworkMap), findsNothing);
    expect(find.byType(LivingMapPreview), findsNothing);
    expect(find.byType(LearnMapPreview), findsOneWidget);
    expect(find.text('Wealth & Assets'), findsOneWidget);
    expect(find.text('What Tijori.ai Is NOT'), findsOneWidget);

    await tester.ensureVisible(find.text('Explore the Tijori map'));
    await tester.tap(find.text('Explore the Tijori map'));
    await tester.pumpAndSettle();
    expect(find.byType(LearnTijoriScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a branch opens its topics; a topic explains itself',
      (tester) async {
    await _pump(tester, const LearnTijoriScreen(), _state());
    expect(find.text('Medicine schedules'), findsNothing);

    await tester.tap(find.text('Senior Citizens'));
    await tester.pumpAndSettle();
    expect(find.text('Medicine schedules'), findsOneWidget);
    expect(find.text('MINDMAP BRANCH'), findsOneWidget);

    await tester.tap(find.text('Medicine schedules'));
    await tester.pumpAndSettle();
    expect(find.text('SENIOR CITIZENS'), findsOneWidget);
    expect(
        find.textContaining('Medication lists and timings.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search finds a topic', (tester) async {
    await _pump(tester, const LearnTijoriScreen(), _state());
    await tester.enterText(find.byType(TextField), 'locker');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('WEALTH & ASSETS'), findsOneWidget);
    expect(find.textContaining('Locations and access information.'),
        findsOneWidget);
  });

  testWidgets('add buttons use the real screens, with the usual rules',
      (tester) async {
    await _pump(tester, const LearnTijoriScreen(),
        _state(role: 'member', records: false));
    await tester.tap(find.text('Wealth & Assets'));
    await tester.pumpAndSettle();

    // Only the owner adds people; a task needs a record first.
    await tester.tap(find.text('+ Family'));
    await tester.pump();
    expect(
        find.text("Only the family's owner can add people."), findsOneWidget);
    await tester.tap(find.text('+ Task'));
    await tester.pump();
    expect(
        find.text('Add a record first, then add tasks to it.'), findsOneWidget);
  });

  testWidgets('the full family map can switch to the Tijori map',
      skip: !learnAboutTijoriEnabled, (tester) async {
    await _pump(
        tester,
        livingFamilyMapEnabled
            ? const LivingMapScreen()
            : const FamilyUniverseScreen(),
        _state());
    await tester.tap(find.text('Learn about Tijori'));
    await tester.pumpAndSettle();
    expect(find.byType(LearnTijoriScreen), findsOneWidget);
    expect(find.byType(FamilyUniverseScreen), findsNothing);
    expect(find.byType(LivingMapScreen), findsNothing);

    await tester.tap(find.text('Your family'));
    await tester.pumpAndSettle();
    expect(
        find.byType(
            livingFamilyMapEnabled ? LivingMapScreen : FamilyUniverseScreen),
        findsOneWidget);
  });

  testWidgets('while switched off, no Learn about Tijori switch anywhere',
      skip: learnAboutTijoriEnabled, (tester) async {
    await _pump(tester, const Scaffold(body: DashboardScreen()), _state());
    expect(find.text('Learn about Tijori'), findsNothing);
    expect(find.byType(MapViewSwitch), findsNothing);
    expect(find.text('Open the full map'), findsOneWidget);
    await _pump(
        tester,
        livingFamilyMapEnabled
            ? const LivingMapScreen()
            : const FamilyUniverseScreen(),
        _state());
    expect(find.text('Learn about Tijori'), findsNothing);
  });
}
