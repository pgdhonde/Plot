// Renders the Home screen to build/home_*.png with real fonts, for a visual
// check. Skipped unless TIJORI_FONTS points at Flutter's material_fonts.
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
import 'package:tijori/screens/dashboard_screen.dart';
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

Record _rec(String id, String category, String title) => Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: title,
      ownerUserId: 'u1',
      fields: const [],
    );

Category _cat(String id, String name, String icon) => Category(
      id: id,
      name: name,
      icon: icon,
      pillar: 'p',
      types: const ['A'],
      fields: const ['F'],
      actions: const [],
      related: const [],
    );

ActivityItem _task(String id, String record, String title, int inDays,
        {String priority = 'Medium'}) =>
    ActivityItem(
      id: id,
      recordId: record,
      kind: 'Task',
      priority: priority,
      due: DateTime.now().add(Duration(days: inDays)),
      status: 'Open',
      title: title,
      notes: '',
      readable: true,
    );

void main() {
  final fonts = Platform.environment['TIJORI_FONTS'];
  testWidgets('home screenshots', skip: fonts == null, (tester) async {
    await tester.runAsync(() async {
      await _font('Roboto', [
        '$fonts/roboto-regular.ttf',
        '$fonts/roboto-medium.ttf',
        '$fonts/roboto-bold.ttf',
      ]);
      await _font('serif', ['$fonts/roboto-light.ttf']);
      await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.6;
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
        _cat('property', 'Properties', 'home'),
        _cat('insurance', 'Insurance', 'shield'),
        _cat('bank', 'Bank accounts', 'bank'),
        _cat('vehicles', 'Vehicles', 'car'),
        _cat('tax', 'Income tax', 'receipt'),
      ]
      ..records = [
        _rec('p1', 'property', 'Pune flat'),
        _rec('b1', 'bank', 'HDFC savings'),
        _rec('i1', 'insurance', "Dad's health cover"),
        _rec('v1', 'vehicles', 'Swift'),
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
    ];

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: TijoriTheme.build(),
          home: Scaffold(
            body: SafeArea(child: DashboardScreen(onOpenActivity: () {})),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 2));

    Future<void> capture(String name) async {
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/home_$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await capture('1_top');
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await tester.pump(const Duration(seconds: 1));
    await capture('2_bottom');
  });
}
