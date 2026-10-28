// Renders the new-look screens (Today, Kya Hai, To-Do, Readiness, More) to
// build/look_*.png with real fonts, for a visual check against the family
// prototype. Skipped unless TIJORI_FONTS points at Flutter's material_fonts.
// TIJORI_WIDE=1 renders a desktop-width window instead of a phone.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/family_plan.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/categories_screen.dart';
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/screens/more_screen.dart';
import 'package:tijori/screens/readiness_screen.dart';
import 'package:tijori/screens/todo_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await loader.load();
}

Record _rec(String id, String category, String title,
        [List<String> fields = const []]) =>
    Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: title,
      ownerUserId: 'u1',
      fields: [
        for (final f in fields)
          EncryptedField(
              fieldKey: f,
              ciphertext: '',
              nonce: '',
              wrappedDek: '',
              keyVersion: 1),
      ],
    );

Category _cat(String id, String name, String icon, String pillar) => Category(
      id: id,
      name: name,
      icon: icon,
      pillar: pillar,
      types: const ['A'],
      fields: const ['Nominee', 'Policy reference', 'Renewal date'],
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

void main() {
  final fonts = Platform.environment['TIJORI_FONTS'];
  final wide = Platform.environment['TIJORI_WIDE'] == '1';

  final screens = <String, Widget Function()>{
    'today': () => DashboardScreen(onOpenActivity: () {}),
    'kyahai': () => const CategoriesScreen(),
    'todo': () => const TodoScreen(),
    'readiness': () => const ReadinessScreen(),
    'more': () => const MoreScreen(),
  };

  for (final entry in screens.entries) {
    testWidgets('look: ${entry.key}', skip: fonts == null, (tester) async {
      await tester.runAsync(() async {
        await _font('Roboto', [
          '$fonts/roboto-regular.ttf',
          '$fonts/roboto-medium.ttf',
          '$fonts/roboto-bold.ttf',
        ]);
        await _font('serif', ['$fonts/roboto-light.ttf']);
        await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
      });
      // Tall canvas so a whole screen fits in one image.
      tester.view.physicalSize =
          wide ? const Size(1300, 2600) : const Size(1080, 6000);
      tester.view.devicePixelRatio = wide ? 1 : 2.6;
      addTearDown(tester.view.reset);

      final state = AppState(
        api: ApiClient(baseUrl: 'http://test'),
        crypto: CryptoService(),
        store: SecureStore(),
      )
        ..userId = 'u1'
        ..displayName = 'Pournima Dhonde'
        ..families = [
          Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner'),
        ]
        ..categories = [
          _cat('property', 'Properties', 'home', 'What you build'),
          _cat('bank', 'Bank accounts', 'bank', 'What you build'),
          _cat('insurance', 'Insurance', 'shield', 'What protects you'),
          _cat('vehicles', 'Vehicles', 'car', 'What you build'),
          _cat('tax', 'Income tax', 'receipt', 'What proves it'),
        ]
        ..records = [
          _rec('p1', 'property', 'Pune flat', ['Address / location']),
          _rec('b1', 'bank', 'HDFC savings', ['Bank name', 'Nominee']),
          _rec('i1', 'insurance', "Dad's health cover",
              ['Insurer', 'Policy reference']),
          _rec('v1', 'vehicles', 'Swift', ['Make and model']),
          _rec('t1', 'tax', 'ITR FY2025–26'),
        ]
        ..plan = FamilyPlan(
          members: {'parents', 'children'},
          assets: {'home', 'health', 'bank'},
          answered: true,
        );
      state.activeFamily = state.families.first;
      state.activities = [
        _task('a1', 'i1', 'Renew health cover', 3, priority: 'High'),
        _task('a2', 'v1', 'Car service', 12),
        _task('a3', 't1', 'Pay advance tax', -2),
        _task('a4', 'p1', 'Find the original sale deed', null),
        _task('a5', 'b1', 'Add a nominee', 1, status: 'Done'),
      ];

      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: TijoriTheme.build(),
            home: Scaffold(body: SafeArea(child: entry.value())),
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 2));

      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/look_${entry.key}${wide ? '_wide' : ''}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
      expect(tester.takeException(), isNull);
    });
  }
}
