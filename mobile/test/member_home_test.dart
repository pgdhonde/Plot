import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/category_detail_screen.dart';
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/screens/family_universe_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/life_pillars_section.dart';
import 'package:tijori/widgets/member_home.dart';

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

Record _rec(String id, String category, String owner) => Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: 'Record $id',
      ownerUserId: owner,
      fields: const [],
    );

AppState _state(String role) {
  final family = Family(id: 'f1', name: 'Mandlik', region: 'IN', role: role);
  return AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('[]', 200)),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..userId = 'me'
    ..displayName = 'Pournima'
    ..families = [family]
    ..activeFamily = family
    ..categories = [
      _cat('property', 'Properties'),
      _cat('insurance', 'Insurance'),
      _cat('loans', 'Loans & liabilities'),
      _cat('health', 'Health records'),
    ]
    // Two of my own properties and one insurance policy…
    ..records = [
      _rec('p1', 'property', 'me'),
      _rec('p2', 'property', 'me'),
      _rec('i1', 'insurance', 'me'),
    ]
    // …and, shared with me, a property and a loan.
    ..sharedInFamily = [
      _rec('p9', 'property', 'admin'),
      _rec('l9', 'loans', 'admin'),
    ];
}

Future<void> _pump(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  // A still family map (the owner's Home), so the screen can settle.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(body: DashboardScreen(onOpenActivity: () {})),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('a member sees their records and what was shared, by category',
      (tester) async {
    await _pump(tester, _state('member'));

    expect(find.byType(MemberHome), findsOneWidget);
    expect(find.text('Your family records'), findsOneWidget);
    // 3 of mine, 2 shared with me, 5 in all.
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Your records'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Shared with you'), findsOneWidget);
    expect(find.text('5 records'), findsOneWidget);

    // Only categories with records, each with "yours · shared".
    expect(find.text('Properties'), findsOneWidget);
    expect(find.text('2 yours · 1 shared'), findsOneWidget);
    expect(find.text('1 yours'), findsOneWidget); // insurance
    expect(find.text('1 shared'), findsOneWidget); // loans
    expect(find.text('Health records'), findsNothing);

    // No family map, pillars or long shared list; Coming up stays.
    expect(find.byType(FamilyMapCard), findsNothing);
    expect(find.byType(LifePillarsSection), findsNothing);
    expect(find.text('Shared by Sharvari Mandlik'), findsNothing);
    await tester.scrollUntilVisible(find.text('Coming up'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Coming up'), findsOneWidget);
  });

  testWidgets('a tile opens that category', (tester) async {
    await _pump(tester, _state('member'));
    await tester.tap(find.text('Properties'));
    await tester.pumpAndSettle();
    expect(find.byType(CategoryDetailScreen), findsOneWidget);
  });

  testWidgets("the owner's Home is unchanged", (tester) async {
    await _pump(tester, _state('owner'));
    expect(find.byType(MemberHome), findsNothing);
    expect(find.byType(FamilyMapCard), findsOneWidget);
  });
}
