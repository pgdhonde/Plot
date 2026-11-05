import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/readiness.dart';
import 'package:tijori/core/readiness_pillars.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/categories_screen.dart';
import 'package:tijori/screens/more_screen.dart';
import 'package:tijori/screens/readiness_screen.dart';
import 'package:tijori/screens/todo_screen.dart';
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

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: 'home',
      pillar: 'What you build',
      types: const ['A'],
      fields: const ['Nominee', 'Policy reference'],
      actions: const [],
      related: const [],
    );

ActivityItem _task(String id, String record, String title, int? inDays,
        {String priority = 'Medium', String status = 'Open'}) =>
    ActivityItem(
      id: id,
      recordId: record,
      kind: 'Task',
      priority: priority,
      due: inDays == null ? null : DateTime.now().add(Duration(days: inDays)),
      status: status,
      title: title,
      notes: '',
      readable: true,
    );

AppState _state() => AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..displayName = 'Pournima Dhonde'
      ..activeFamily =
          Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')
      ..families = [
        Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner'),
      ]
      ..categories = [_cat('insurance', 'Insurance'), _cat('tax', 'Tax')]
      ..records = [
        _rec('r1', 'insurance', 'Family health cover'),
        _rec('r2', 'tax', 'ITR 2026'),
      ]
      ..activities = [
        _task('a', 'r1', 'Renew health cover', -2, priority: 'High'),
        _task('b', 'r2', 'File the return', 5),
        _task('c', 'r2', 'Collect Form 16', null),
        _task('d', 'r1', 'Add nominee', 1, status: 'Done'),
      ];

Future<void> _pump(WidgetTester tester, Widget child,
    {Size size = const Size(1080, 2400), double ratio = 2.5}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: _state(),
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(body: child),
    ),
  ));
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  test('readiness checks fall into the four pillars', () {
    expect(pillarOf(const ReadinessCheck.field('Nominee', 30, fields: [])),
        ReadinessPillar.protected);
    expect(pillarOf(const ReadinessCheck.field('Renewal date', 15, fields: [])),
        ReadinessPillar.actionable);
    expect(
        pillarOf(
            const ReadinessCheck.field('Policy reference', 15, fields: [])),
        ReadinessPillar.provable);
    expect(pillarOf(const ReadinessCheck.field('Insurer', 15, fields: [])),
        ReadinessPillar.discoverable);
  });

  for (final (name, size, ratio) in [
    ('phone', const Size(1080, 2400), 2.5),
    ('wide', const Size(1500, 1000), 1.0),
  ]) {
    testWidgets('To-Do: the Kya Karna Hai board ($name)', (tester) async {
      await _pump(tester, const TodoScreen(), size: size, ratio: ratio);
      // Opens on the Kya Karna Hai board.
      expect(find.text('Family tasks'), findsOneWidget);
      expect(find.text('Total tasks'), findsOneWidget);
      expect(find.text('Collect Form 16'), findsOneWidget);
      expect(find.text('Renew health cover'), findsOneWidget);
      // Completed work is listed last; the Completed tab shows only it.
      expect(find.text('Add nominee'), findsOneWidget);
      final pending = find.textContaining('Pending ', findRichText: true).first;
      await tester.ensureVisible(pending);
      await tester.pumpAndSettle();
      await tester.tap(pending);
      await tester.pumpAndSettle();
      expect(find.text('Add nominee'), findsNothing);
      final completed =
          find.textContaining('Completed ', findRichText: true).first;
      await tester.ensureVisible(completed);
      await tester.pumpAndSettle();
      await tester.tap(completed);
      await tester.pumpAndSettle();
      expect(find.text('Add nominee'), findsOneWidget);
      expect(find.text('Collect Form 16'), findsNothing);

      // Only the board: no journey bar or section tabs.
      expect(find.text('Today'), findsNothing);
      expect(find.text('My family'), findsNothing);
      expect(find.text('Family To-Do'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Readiness: score, pillars and a pillar page ($name)',
        (tester) async {
      await _pump(tester, const ReadinessScreen(), size: size, ratio: ratio);
      expect(find.text('Discoverable'), findsOneWidget);
      expect(find.text('Protected'), findsOneWidget);
      await tester.ensureVisible(find.text('Protected'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Protected'));
      await tester.pumpAndSettle();
      expect(find.text('Turn a gap into progress'), findsOneWidget);
      expect(find.text('Family health cover'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Kya Hai and Account render ($name)', (tester) async {
      await _pump(tester, const CategoriesScreen(), size: size, ratio: ratio);
      expect(find.text('Insurance'), findsOneWidget);
      await _pump(tester, const MoreScreen(), size: size, ratio: ratio);
      // The studio banner and tool grid are gone.
      expect(find.text('Guided plans'), findsNothing);
      expect(find.text('Family universe'), findsNothing);
      double y(String t) => tester.getTopLeft(find.text(t)).dy;
      // People & helpers sits just above Recovery.
      expect(y('People & helpers'), lessThan(y('Recovery')));
      // Privacy policy comes after Link a device.
      await tester.ensureVisible(find.text('Privacy policy'));
      await tester.pumpAndSettle();
      expect(y('Privacy policy'), greaterThan(y('Link a device')));
      expect(tester.takeException(), isNull);
    });
  }
}
