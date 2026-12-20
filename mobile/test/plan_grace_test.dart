import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/data_export.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/plan_models.dart';
import 'package:tijori/screens/keep_records_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/grace_widgets.dart';

/// The grace period in the app (ADR-018 phase 3a): the banner, choosing
/// what to keep, the downgrade warning and Download my data.

const _ends = '2027-03-12T10:00:00+00:00';

Map<String, dynamic> _plan({bool grace = true}) => {
      'enforced': true,
      'plan': 'free',
      'state': grace ? 'grace' : 'ended',
      'source': 'trial',
      'ends_at': null,
      'grace_ends_at': grace ? _ends : null,
      'grace_from_plan': grace ? 'trial' : null,
      'at_risk': grace
          ? {'records': 3, 'categories': 2, 'files': 2, 'storage_mb': 5}
          : null,
      'usage': {'storage_bytes': 0},
    };

Map<String, dynamic> _grace({Set<String> chosen = const {}}) {
  // Bank: b1..b4, oldest first; Free keeps 3 (chosen first, then oldest).
  final banks = ['b1', 'b2', 'b3', 'b4'];
  final picked = [for (final b in banks) if (chosen.contains(b)) b];
  final kept = {
    ...picked,
    ...[for (final b in banks) if (!chosen.contains(b)) b].take(3 - picked.length),
  };
  return {
    'grace_ends_at': _ends,
    'grace_from_plan': 'trial',
    'limits': {'id': 'free', 'records_per_category': 3, 'storage_bytes': 0},
    'at_risk': {'records': 2, 'categories': 2, 'files': 1, 'storage_mb': 1},
    'families': [
      {
        'family_id': 'f1',
        'records': [
          for (final b in banks)
            {
              'id': b,
              'category': 'bank',
              'keepable': true,
              'kept': kept.contains(b),
              'chosen': chosen.contains(b),
            },
          {
            'id': 'p1',
            'category': 'pets',
            'keepable': false,
            'kept': false,
            'chosen': false,
          },
        ],
        'files': [
          {'id': 'doc1', 'record_id': 'b1', 'size_bytes': 2048, 'kept': false,
           'chosen': false},
        ],
      },
    ],
  };
}

Map<String, dynamic> _record(String id, String category, String title) => {
      'id': id,
      'family_id': 'f1',
      'category': category,
      'subtype_meta': '',
      'title_meta': title,
      'owner_user_id': 'u1',
      'fields': <dynamic>[],
    };

class _Server {
  final kept = <List<String>>[];

  AppState state({bool grace = true}) => AppState(
        api: ApiClient(
          baseUrl: 'http://test',
          client: MockClient((r) async {
            final path = r.url.path;
            if (path.endsWith('/plan')) {
              return http.Response(jsonEncode(_plan(grace: grace)), 200);
            }
            if (path.endsWith('/plan/grace')) {
              return http.Response(jsonEncode(_grace()), 200);
            }
            if (path.endsWith('/plan/keep')) {
              final body = jsonDecode(r.body) as Map<String, dynamic>;
              final records = [for (final x in body['records'] as List) '$x'];
              kept.add(records);
              return http.Response(
                  jsonEncode(_grace(chosen: records.toSet())), 200);
            }
            if (path.endsWith('/families/f1/records')) {
              return http.Response(
                  jsonEncode([
                    _record('b1', 'bank', 'SBI salary'),
                    _record('b2', 'bank', 'HDFC savings'),
                    _record('b3', 'bank', 'ICICI joint'),
                    _record('b4', 'bank', 'Axis old'),
                    _record('p1', 'pets', 'Bruno'),
                  ]),
                  200);
            }
            return http.Response('{"detail":"not found"}', 404);
          }),
        ),
        crypto: CryptoService(),
        store: SecureStore(),
      );
}

Future<void> _pump(WidgetTester tester, AppState state, Widget home) async {
  tester.view.physicalSize = const Size(420, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the plan and records read the grace fields', () {
    final p = PlanStatus.fromJson(_plan());
    expect(p.inGrace, isTrue);
    expect(p.graceFromPlan, 'trial');
    expect(p.atRisk!.summary, '3 records in 2 categories and 2 documents (5 MB)');
    expect(PlanStatus.fromJson(_plan(grace: false)).inGrace, isFalse);
    expect(Record.fromJson({..._record('b1', 'bank', 'x'), 'view_only': true})
        .viewOnly, isTrue);
    expect(Record.fromJson(_record('b1', 'bank', 'x')).viewOnly, isFalse);
  });

  testWidgets('the banner says what will be deleted and when',
      (tester) async {
    final state = _Server().state();
    await state.loadAccountPlan();
    await _pump(tester, state, const Scaffold(body: GraceBanner()));
    expect(find.text('Records will be deleted on 12 Mar 2027'), findsOneWidget);
    expect(find.textContaining('3 records in 2 categories and 2 documents'),
        findsOneWidget);
    expect(find.text('Choose what to keep'), findsOneWidget);
    expect(find.text('Download my data'), findsOneWidget);
  });

  testWidgets('no banner without a grace period', (tester) async {
    final state = _Server().state(grace: false);
    await state.loadAccountPlan();
    await _pump(tester, state, const Scaffold(body: GraceBanner()));
    expect(find.byKey(const ValueKey('grace-banner')), findsNothing);
  });

  testWidgets('choosing what to keep: titles, limits, and what is saved',
      (tester) async {
    final server = _Server();
    final state = server.state();
    await _pump(tester, state, const KeepRecordsScreen());

    // Titles come from this device's copy; Pets can't be kept on Free.
    expect(find.text('SBI salary'), findsOneWidget);
    expect(find.text('Axis old'), findsOneWidget);
    expect(find.textContaining("can't be kept and will be deleted"),
        findsOneWidget);
    // Free has no storage: every document goes.
    expect(find.textContaining('all 1 uploaded document will be deleted'),
        findsOneWidget);

    bool ticked(String id) => tester
        .widget<CheckboxListTile>(find.byKey(ValueKey('keep-$id')))
        .value!;
    expect([for (final b in ['b1', 'b2', 'b3', 'b4']) ticked(b)],
        [true, true, true, false]);

    // A 4th is refused: untick one first.
    await tester.tap(find.byKey(const ValueKey('keep-b4')));
    await tester.pump();
    expect(find.textContaining('Untick one first'), findsOneWidget);
    expect(ticked('b4'), isFalse);

    await tester.tap(find.byKey(const ValueKey('keep-b2')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('keep-b4')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('keep-save')));
    await tester.pumpAndSettle();
    expect(server.kept.single, unorderedEquals(['b1', 'b3', 'b4']));
    expect([for (final b in ['b1', 'b2', 'b3', 'b4']) ticked(b)],
        [true, false, true, true]);
  });

  testWidgets('the downgrade warning lists what goes and needs a yes',
      (tester) async {
    final state = _Server().state();
    bool? answer;
    await _pump(
      tester,
      state,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => answer = await showDowngradeWarning(
              context,
              planById('base'),
              const AtRisk(
                  records: 4, categories: 1, categoryIds: ['pets'], files: 0),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text("Base doesn't include everything you have"),
        findsOneWidget);
    expect(find.textContaining('4 records in 1 category'), findsOneWidget);
    expect(find.textContaining('Categories: pets'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answer, isFalse);

    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to Base'));
    await tester.pumpAndSettle();
    expect(answer, isTrue);
  });

  test('Download my data: PDF, exact JSON and documents in safe paths',
      () async {
    final zip = await buildDataZip(
      account: 'owner@example.com',
      at: DateTime(2026, 12, 5, 10),
      records: [
        ExportRecord(
          family: 'Dhonde',
          category: 'Bank accounts',
          title: 'SBI / salary',
          values: const {'Bank name': 'भारतीय स्टेट बैंक', 'IFSC': 'SBIN0001'},
          files: [
            ExportFile(name: 'passbook.pdf', bytes: Uint8List.fromList([1, 2])),
            ExportFile(name: 'passbook.pdf', bytes: Uint8List.fromList([3])),
            ExportFile(name: '../secret.txt', bytes: Uint8List.fromList([4])),
          ],
        ),
      ],
    );
    final archive = ZipDecoder().decodeBytes(zip);
    final names = [for (final f in archive.files) f.name];
    expect(names, containsAll([
      'Tijori data/Tijori records.pdf',
      'Tijori data/records.json',
      'Tijori data/README.txt',
      'Tijori data/documents/Dhonde/Bank accounts/SBI _ salary/passbook.pdf',
      'Tijori data/documents/Dhonde/Bank accounts/SBI _ salary/passbook (2).pdf',
      'Tijori data/documents/Dhonde/Bank accounts/SBI _ salary/__secret.txt',
    ]));
    expect(names.where((n) => n.contains('/../')), isEmpty);
    final json = jsonDecode(utf8.decode(
            archive.findFile('Tijori data/records.json')!.content as List<int>))
        as Map<String, dynamic>;
    final record = (json['records'] as List).single as Map<String, dynamic>;
    expect((record['details'] as Map)['Bank name'], 'भारतीय स्टेट बैंक');
    final pdf = archive.findFile('Tijori data/Tijori records.pdf')!;
    expect(utf8.decode((pdf.content as List<int>).take(5).toList()), '%PDF-');
    expect(exportFileName(DateTime(2026, 12, 5)), 'tijori-data-2026-12-05.zip');
  });

  test('Download my data: files too large for the ZIP are listed, not lost',
      () async {
    final zip = await buildDataZip(
      account: 'owner@example.com',
      at: DateTime(2026, 12, 20, 10),
      records: [
        ExportRecord(
          family: 'Dhonde',
          category: 'Health',
          title: 'MRI',
          values: const {},
          files: [
            ExportFile(name: 'report.pdf', bytes: Uint8List.fromList([1])),
          ],
          largeFiles: const ['mri-scan.pdf'],
        ),
      ],
    );
    final archive = ZipDecoder().decodeBytes(zip);
    final names = [for (final f in archive.files) f.name];
    expect(names.where((n) => n.contains('mri-scan')), isEmpty);
    final readme = utf8.decode(
        archive.findFile('Tijori data/README.txt')!.content as List<int>);
    expect(readme, contains('1 large document(s), over 50 MB'));
    expect(readme, contains('MRI: mri-scan.pdf'));
    final json = jsonDecode(utf8.decode(
            archive.findFile('Tijori data/records.json')!.content as List<int>))
        as Map<String, dynamic>;
    final record = (json['records'] as List).single as Map<String, dynamic>;
    expect(record['documents'], ['report.pdf']);
    expect(record['documents_not_included'], ['mri-scan.pdf']);
  });
}
