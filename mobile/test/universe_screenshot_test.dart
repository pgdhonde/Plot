// Renders the family universe (worlds → categories → records) to
// build/universe_*.png with real fonts, for a visual check. Skipped unless
// TIJORI_FONTS points at Flutter's material_fonts folder.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/family_universe_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(
        ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await loader.load();
}

Record _rec(String id, String category, String title,
        {String ownerName = '', String owner = 'u1'}) =>
    Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: title,
      ownerUserId: owner,
      ownerName: ownerName,
      fields: const [],
    );

Category _cat(String id, String icon) => Category(
      id: id,
      name: id,
      icon: icon,
      pillar: 'p',
      types: const ['A'],
      fields: const ['F'],
      actions: const [],
      related: const [],
    );

void main() {
  final fonts = Platform.environment['TIJORI_FONTS'];
  testWidgets('screenshots', skip: fonts == null, (tester) async {
    await tester.runAsync(() async {
      await _font('Roboto', [
        '$fonts/roboto-regular.ttf',
        '$fonts/roboto-medium.ttf',
        '$fonts/roboto-bold.ttf',
      ]);
      // Stand-in for the device serif font.
      await _font('serif', ['$fonts/roboto-light.ttf']);
      await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
    });
    final wide = Platform.environment['TIJORI_WIDE'] == '1';
    tester.view.physicalSize =
        wide ? const Size(1400, 760) : const Size(1080, 2340);
    tester.view.devicePixelRatio = wide ? 1 : 2.6;
    addTearDown(tester.view.reset);

    final taxTitles = [
      'Prashant ITR FY2025–26', 'Pournima ITR FY2025–26', 'Form 16 collection',
      'Capital gains statements', 'Advance tax receipts', 'Tax deduction proofs',
      'Property TDS reference', 'Tax notice response file', 'Old return copy',
      'Refund tracking',
    ];
    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..activeFamily =
          Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')
      ..categories = [
        _cat('legal', 'scale'), _cat('digital', 'cloud'), _cat('tax', 'receipt'),
        _cat('ids', 'id-card'), _cat('vault', 'archive'),
      ]
      ..records = [
        for (final (i, t) in taxTitles.indexed) _rec('t$i', 'tax', t),
        for (var i = 0; i < 11; i++) _rec('l$i', 'legal', 'Deed $i'),
        for (var i = 0; i < 9; i++) _rec('p$i', 'property', 'Home $i'),
        for (var i = 0; i < 6; i++) _rec('h$i', 'insurance', 'Cover $i'),
      ]
      ..sharedInFamily = [
        _rec('s1', 'tax', 'Aarohi Form 16', ownerName: 'Aarohi', owner: 'u2'),
      ];
    state.activities = [
      const ActivityItem(
        id: 'a1', recordId: 't0', kind: 'Task', priority: 'High',
        due: null, status: 'Open', title: '', notes: '', readable: true,
      ),
      const ActivityItem(
        id: 'a2', recordId: 't3', kind: 'Task', priority: 'High',
        due: null, status: 'Open', title: '', notes: '', readable: true,
      ),
    ];

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: TijoriTheme.build(),
          home: const FamilyUniverseScreen(),
        ),
      ),
    ));

    Future<void> capture(String name) async {
      // The map keeps moving, so step through frames instead of waiting
      // for it to stop.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/universe_$name${wide ? '_wide' : ''}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await capture('1_worlds');
    await tester.tap(find.text('What proves it'));
    await capture('2_categories');
    await tester.tap(find.text('Income tax').last);
    await capture('3_records');
  });
}
