import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/task_board.dart';

ActivityItem _task(
  String id,
  String title, {
  String record = 'b1',
  String priority = 'Medium',
  int? inDays,
  String status = 'Open',
  String stage = '',
  String assignee = '',
  String? instruction,
  bool mine = true,
}) =>
    ActivityItem(
      id: id,
      recordId: record,
      kind: 'Task',
      priority: priority,
      due: inDays == null ? null : DateTime.now().add(Duration(days: inDays)),
      status: status,
      title: title,
      notes: 'Notes for $title',
      readable: true,
      stage: stage,
      assigneeName: assignee,
      instructionId: instruction,
      mine: mine,
    );

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: 'bank',
      pillar: 'p',
      types: const ['A'],
      fields: const ['F'],
      actions: const [],
      related: const [],
    );

final _deleted = <String>[];

AppState _state() => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.method == 'DELETE') _deleted.add(r.url.path);
          return http.Response('{}', 200);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..displayName = 'Pournima Dhonde'
      ..categories = [
        _cat('bank', 'Bank accounts'),
        _cat('investments', 'Investments')
      ]
      ..records = [
        Record(
            id: 'b1',
            familyId: 'f1',
            category: 'bank',
            subtype: '',
            title: 'HDFC Savings',
            ownerUserId: 'u1',
            fields: const []),
        Record(
            id: 'i1',
            familyId: 'f1',
            category: 'investments',
            subtype: '',
            title: 'SBI Bluechip Fund',
            ownerUserId: 'u1',
            fields: const []),
      ]
      ..activities = [
        _task('t1', 'Check standing instructions',
            priority: 'High',
            inDays: -1,
            assignee: 'Father',
            instruction: 'ins1'),
        _task('t2', 'Update nominee',
            record: 'i1', priority: 'High', inDays: 1, stage: 'doing'),
        _task('t3', 'File the statement', priority: 'Low', inDays: 20),
        _task('t4', 'Old done task', status: 'Done', stage: 'done'),
      ]
      ..assignedToMe = [
        _task('t5', 'Help with the deed', record: 'x', mine: false),
      ];

Future<void> _pump(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: const Scaffold(body: SingleChildScrollView(child: TaskBoard())),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(_deleted.clear);

  testWidgets('counts, columns and what each row shows', (tester) async {
    await _pump(tester, _state());

    // Total 5 · high priority (open) 2 · due in 7 days 1 · completed 1.
    expect(find.text('5'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('WHO WILL DO IT'), findsOneWidget);
    expect(find.text('Check standing instructions'), findsOneWidget);
    expect(find.text('Notes for Check standing instructions'), findsOneWidget);
    expect(find.text('HDFC Savings'), findsNWidgets(3)); // three tasks on it
    expect(find.text('1d overdue'), findsOneWidget);
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('Father'), findsOneWidget);
    expect(find.text('From card'), findsOneWidget);
    expect(find.text('Assigned to you'), findsOneWidget);
    expect(find.text('In progress'), findsWidgets);
    // The finished task sinks to the bottom.
    expect(
        tester.getTopLeft(find.text('Old done task')).dy >
            tester.getTopLeft(find.text('File the statement')).dy,
        isTrue);
  });

  testWidgets('tabs, filters and search narrow the list', (tester) async {
    await _pump(tester, _state());

    await tester.tap(find.textContaining('In progress ', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('Update nominee'), findsOneWidget);
    expect(find.text('Check standing instructions'), findsNothing);

    await tester.tap(find.textContaining('All ', findRichText: true).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All priorities'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Low').last);
    await tester.pumpAndSettle();
    expect(find.text('File the statement'), findsOneWidget);
    expect(find.text('Update nominee'), findsNothing);

    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(find.text('All priorities'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'bluechip');
    await tester.pumpAndSettle();
    expect(find.text('Update nominee'), findsOneWidget);
    expect(find.text('File the statement'), findsNothing);
  });

  testWidgets('delete asks first; others\' tasks cannot be edited',
      (tester) async {
    final state = _state();
    await _pump(tester, state);

    // The task assigned to me by someone else: no edit, no delete.
    final buttons = tester.widgetList<IconButton>(find.byType(IconButton));
    expect(buttons.where((b) => b.onPressed == null).length, 2);

    await tester.tap(find.byTooltip('Delete task').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete this task?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_deleted, isEmpty);

    await tester.tap(find.byTooltip('Delete task').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(_deleted, hasLength(1));
    expect(state.activities, hasLength(3));
  });
}
