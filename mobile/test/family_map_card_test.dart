import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/family_worlds.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/screens/family_universe_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/family_network_map.dart';

Record _rec(String id, String category) => Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: 'Record $id',
      ownerUserId: 'u1',
      fields: const [],
    );

AppState _state() => AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..displayName = 'Pournima Dhonde'
      ..families = [
        Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner'),
      ]
      ..activeFamily =
          Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')
      ..records = [_rec('a', 'property'), _rec('b', 'tax'), _rec('c', 'tax')];

Future<void> _pumpHome(WidgetTester tester, {required bool still}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  if (still) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: _state(),
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: const Scaffold(body: DashboardScreen()),
    ),
  ));
}

void main() {
  testWidgets('Home opens with the family map instead of the old banner',
      skip: livingFamilyMapEnabled, (tester) async {
    await _pumpHome(tester, still: true);
    await tester.pumpAndSettle();

    expect(find.byType(FamilyMapCard), findsOneWidget);
    expect(find.text('Beautifully taken care of.'), findsNothing);
    expect(find.text('Show my next best move'), findsNothing);
    expect(find.textContaining(', Pournima'), findsOneWidget);
    expect(find.text('Dhonde family'), findsOneWidget);
    expect(find.text('3 records · 0 categories'), findsOneWidget);
    for (final w in familyWorlds) {
      expect(find.text(w.name), findsOneWidget);
    }
    expect(find.text('N-01 / MAPPED'), findsOneWidget);
    expect(find.byTooltip('Find anything'), findsOneWidget);
    // The worlds row and the universe tile were folded into the map.
    expect(find.text('Your worlds'), findsNothing);
    expect(find.text('Family universe'), findsNothing);
  });

  testWidgets('tapping a world opens the full map at that world',
      skip: livingFamilyMapEnabled, (tester) async {
    await _pumpHome(tester, still: true);
    await tester.pumpAndSettle();

    await tester.tap(find.text('What proves it'));
    await tester.pumpAndSettle();
    expect(find.byType(FamilyUniverseScreen), findsOneWidget);
    expect(find.text('CATEGORY CONSTELLATION'), findsOneWidget);
    expect(find.text('Income tax'), findsOneWidget);
    expect(find.text('2 records'), findsOneWidget);
  });

  testWidgets('the map keeps moving, and stays still with reduce motion',
      skip: livingFamilyMapEnabled, (tester) async {
    await _pumpHome(tester, still: false);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(FamilyNetworkMap), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isTrue);
    // Leave the screen so the motion stops before the test ends.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with reduce motion nothing keeps animating', (tester) async {
    await _pumpHome(tester, still: true);
    await tester.pumpAndSettle(); // would time out if anything kept moving
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
