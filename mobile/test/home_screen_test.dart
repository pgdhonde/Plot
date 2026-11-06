import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/home_widgets.dart';

ActivityItem _task(String id, String title, int inDays,
        {String status = 'Open'}) =>
    ActivityItem(
      id: id,
      recordId: 'r1',
      kind: 'Task',
      priority: 'Medium',
      due: DateTime.now().add(Duration(days: inDays)),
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
      ..families = [
        Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner'),
      ];

Future<void> _pump(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(body: DashboardScreen(onOpenActivity: () {})),
    ),
  ));
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  test('greeting follows the time of day', () {
    expect(greetingFor(DateTime(2026, 1, 1, 8)), 'Good morning');
    expect(greetingFor(DateTime(2026, 1, 1, 14)), 'Good afternoon');
    expect(greetingFor(DateTime(2026, 1, 1, 20)), 'Good evening');
  });

  testWidgets('greets by first name; coming up is soonest first, done hidden',
      (tester) async {
    final state = _state()
      ..activities = [
        _task('a', 'Car service', 12),
        _task('b', 'Pay advance tax', -2),
        _task('c', 'Renew cover', 3),
        _task('d', 'Already done', 1, status: 'Done'),
      ];
    await _pump(tester, state);

    expect(find.textContaining(', Pournima'), findsOneWidget);
    await tester.dragUntilVisible(find.text('Car service'),
        find.byType(ListView).first, const Offset(0, -200));
    await tester.pump();
    expect(find.text('Already done'), findsNothing);
    final order = [
      for (final t in ['Pay advance tax', 'Renew cover', 'Car service'])
        tester.getTopLeft(find.text(t)).dy,
    ];
    expect(order, orderedEquals([...order]..sort()));
    expect(find.textContaining('2 days overdue'), findsOneWidget);
    expect(find.text('Your worlds'), findsNothing); // the map replaces it
  });

  testWidgets('empty family: nothing due, setup invitation', (tester) async {
    await _pump(tester, _state());
    expect(find.text("Let's add your family's first record."), findsOneWidget);
    // The family plan card, tiles and readiness box are no longer on Home.
    expect(find.text('Set up in 1 minute'), findsNothing);
    expect(find.text("Let's make progress today."), findsNothing);
    expect(find.text('Pick up any thread of family life.'), findsNothing);
    expect(find.text('Explore my readiness ↗'), findsNothing);
    await tester.dragUntilVisible(find.text('Nothing due right now'),
        find.byType(ListView).first, const Offset(0, -200));
    await tester.pump();
    expect(find.text('Nothing due right now'), findsOneWidget);
    expect(find.text('Recently added'), findsNothing);
  });
}
