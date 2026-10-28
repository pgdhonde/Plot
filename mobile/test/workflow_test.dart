import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/record_detail_screen.dart';
import 'package:tijori/screens/todo_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/workflow_widgets.dart';

Record _rec() => Record(
      id: 'r1',
      familyId: 'f1',
      category: 'property',
      subtype: 'Apartment',
      title: 'Dadar flat',
      ownerUserId: 'u1',
      fields: const [],
    );

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: 'home',
      pillar: 'p',
      types: const ['Apartment'],
      fields: const ['Address / location'],
      actions: const [],
      related: const [],
    );

ActivityItem _step({
  String id = 'a1',
  String stage = 'evidence',
  String evidence = 'Deed in locker 4',
  List<String> requires = const ['legal'],
  List<String> reviewed = const [],
  bool mine = true,
  String status = 'Open',
}) =>
    ActivityItem(
      id: id,
      recordId: mine ? 'r1' : 'r9',
      kind: 'Task',
      priority: 'High',
      due: DateTime.now().add(const Duration(days: 5)),
      status: status,
      title: 'Find the original sale deed',
      notes: '',
      readable: true,
      stage: stage,
      instructionId: 'i1',
      requires: requires,
      reviewed: reviewed,
      evidence: evidence,
      mine: mine,
      ownerName: mine ? '' : 'Prashant',
      recordTitle: mine ? '' : 'Pune flat',
      recordCategory: 'property',
    );

/// Requests the app sends, and a reply that echoes the task with [replyStage].
final _requests = <http.Request>[];

AppState _state({String replyStage = 'review', int status = 200}) {
  _requests.clear();
  final api = ApiClient(
    baseUrl: 'http://test',
    client: MockClient((req) async {
      _requests.add(req);
      if (status != 200) {
        return http.Response(
            jsonEncode({'detail': 'Review the linked categories first: legal'}),
            status);
      }
      return http.Response(
        jsonEncode({
          'id': 'a1',
          'record_id': 'r1',
          'kind': 'Task',
          'priority': 'High',
          'due': null,
          'status': replyStage == 'done' ? 'Done' : 'Open',
          'content': null,
          'created_at': '2026-10-20T00:00:00',
          'stage': replyStage,
          'instruction_id': 'i1',
          'requires': ['legal'],
          'reviewed': [],
          'mine': true,
        }),
        200,
      );
    }),
  );
  return AppState(api: api, crypto: CryptoService(), store: SecureStore())
    ..userId = 'u1'
    ..displayName = 'Pournima Dhonde'
    ..activeFamily = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')
    ..families = [Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')]
    ..categories = [_cat('property', 'Property'), _cat('legal', 'Legal')]
    ..records = [_rec()]
    ..contacts = const [
      ContactItem(
        id: 'c1',
        email: 'rohan@example.com',
        name: 'Rohan',
        relation: 'family',
        relationship: 'Brother',
        status: 'active',
      ),
    ];
}

Future<void> _pump(WidgetTester tester, AppState state, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pump(const Duration(seconds: 1));
}

Widget _opener(ActivityItem item) => Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () => showTaskWorkflow(context, item),
            child: const Text('open'),
          ),
        ),
      ),
    );

void main() {
  testWidgets('the workflow sheet shows stages and sends the next stage',
      (tester) async {
    final item = _step();
    final state = _state()..activities = [item];
    await _pump(tester, state, _opener(item));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Find the original sale deed'), findsOneWidget);
    expect(find.text('Evidence recorded'), findsWidgets);
    expect(find.text('1 linked checks'), findsOneWidget);

    await tester.tap(find.text('Send for family review'));
    await tester.pumpAndSettle();
    expect(_requests.single.method, 'PATCH');
    expect(_requests.single.url.path, '/api/v1/activities/a1');
    expect(jsonDecode(_requests.single.body), {'stage': 'review'});
    expect(find.text('Sent for review'), findsOneWidget);
  });

  testWidgets("the owner's approval shows the server's gate message",
      (tester) async {
    final item = _step(stage: 'review');
    final state = _state(status: 422)..activities = [item];
    await _pump(tester, state, _opener(item));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve & complete'));
    await tester.pumpAndSettle();
    expect(find.text('Review the linked categories first: legal'),
        findsOneWidget);
  });

  testWidgets('tabs: people, evidence and linked checks', (tester) async {
    final item = _step();
    final state = _state()..activities = [item];
    await _pump(tester, state, _opener(item));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    expect(find.text('Responsible person'), findsOneWidget);
    expect(find.text('Helper or professional'), findsOneWidget);

    await tester.tap(find.text('Evidence'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Deed in locker 4'), findsOneWidget);

    await tester.tap(find.text('Checks'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, 'Legal'), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Legal'));
    await tester.pumpAndSettle();
    expect(jsonDecode(_requests.last.body), {'reviewed': ['legal']});
  });

  testWidgets('an assignee cannot approve and sees only the task',
      (tester) async {
    final item = _step(stage: 'review', mine: false);
    final state = _state()..assignedToMe = [item];
    await _pump(tester, state, _opener(item));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Approve & complete'), findsNothing);
    expect(find.text('Waiting for the owner to approve'), findsOneWidget);
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Assigned to you by Prashant'), findsOneWidget);
    expect(find.textContaining('not the record'), findsOneWidget);
  });

  testWidgets('record page: instruction and its steps', (tester) async {
    final state = _state()
      ..activities = [_step(), _step(id: 'a2', stage: 'done', status: 'Done')]
      ..instructions = {
        'r1': RecordInstruction(
          id: 'i1',
          recordId: 'r1',
          instruction: 'KEEP the Dadar house for family use.',
          why: 'A safe home for the family.',
          precaution: 'No token advance without written go-ahead.',
          decision: 'Recorded family direction',
          reviewOn: DateTime(2026, 12, 1),
          readable: true,
        ),
      };
    await _pump(tester, state,
        RecordDetailScreen(record: _rec(), preloadedValues: const {}));
    await tester.ensureVisible(find.text('Kya Karna Hai').last);
    await tester.tap(find.text('Kya Karna Hai').last);
    await tester.pumpAndSettle();

    expect(find.text('KEEP the Dadar house for family use.'), findsOneWidget);
    expect(find.text('No token advance without written go-ahead.'),
        findsOneWidget);
    expect(find.text('1 / 2 steps done'), findsOneWidget);
    await tester.dragUntilVisible(find.text('From instruction to completed work'),
        find.byType(CustomScrollView), const Offset(0, -250));
    expect(find.text('1. Find the original sale deed'), findsOneWidget);
    expect(find.text('Add a step'), findsOneWidget);
  });

  testWidgets('To-Do: assigned to me and approvals', (tester) async {
    final state = _state()
      ..activities = [_step(stage: 'review')]
      ..assignedToMe = [_step(id: 'b1', stage: 'doing', mine: false)];
    await _pump(tester, state, const Scaffold(body: TodoScreen()));
    expect(find.text('1 family approvals'), findsOneWidget);
    await tester.tap(find.text('My family'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('Assigned to me'),
        find.byType(ListView).first, const Offset(0, -200));
    await tester.pump();
    expect(find.text('Assigned to me'), findsOneWidget);
    expect(find.textContaining('Pune flat'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
