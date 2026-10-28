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
    expect(
        pillarOf(const ReadinessCheck.field('Renewal date', 15, fields: [])),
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
    testWidgets('To-Do: next best move, attention and library ($name)',
        (tester) async {
      await _pump(tester, const TodoScreen(), size: size, ratio: ratio);
      expect(find.text('Make room for life.', findRichText: true),
          findsNothing); // part of a rich headline
      expect(find.textContaining('Make room for life.', findRichText: true),
          findsOneWidget);
      // The overdue, high-priority task is the next best move.
      expect(find.text('Renew health cover'), findsWidgets);
      expect(find.text('0 linked checks'), findsOneWidget);
      expect(find.text('0 family approvals'), findsOneWidget);
      expect(find.text('0 waiting on help'), findsOneWidget);

      await tester.tap(find.text('All tasks').first);
      await tester.pumpAndSettle();
      expect(find.text('Family task library'), findsOneWidget);
      expect(find.text('Collect Form 16'), findsOneWidget);
      expect(find.text('Add nominee'), findsNothing); // done is hidden

      await tester.tap(find.text('My family'));
      await tester.pumpAndSettle();
      expect(find.text('Pournima Dhonde'), findsOneWidget);

      await tester.tap(find.text('Updates'));
      await tester.pumpAndSettle();
      expect(find.text('Add nominee'), findsOneWidget);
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

    testWidgets('Kya Hai and More render ($name)', (tester) async {
      await _pump(tester, const CategoriesScreen(), size: size, ratio: ratio);
      expect(find.text('Insurance'), findsOneWidget);
      await _pump(tester, const MoreScreen(), size: size, ratio: ratio);
      expect(find.text('Guided plans'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
