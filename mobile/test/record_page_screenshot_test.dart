// Renders a record's page to build/record_*.png with real fonts, for a
// visual check. Skipped unless TIJORI_FONTS points at material_fonts.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/record_detail_screen.dart';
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

void main() {
  final fonts = Platform.environment['TIJORI_FONTS'];
  testWidgets('record page screenshots', skip: fonts == null, (tester) async {
    await tester.runAsync(() async {
      await _font('Roboto', [
        '$fonts/roboto-regular.ttf',
        '$fonts/roboto-medium.ttf',
        '$fonts/roboto-bold.ttf',
      ]);
      await _font('serif', ['$fonts/roboto-light.ttf']);
      await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
    });
    final wide = Platform.environment['TIJORI_WIDE'] == '1';
    tester.view.physicalSize =
        wide ? const Size(1500, 900) : const Size(1080, 2340);
    tester.view.devicePixelRatio = wide ? 1 : 2.6;
    addTearDown(tester.view.reset);

    final values = {
      'Address / location': 'Flat 1203, Lodha Park, Worli, Mumbai',
      'Area and unit': '1,250 sq ft',
      'Estimated value': '2,40,00,000',
      'Ownership status': 'Joint (self & spouse)',
      'Property tax account number': 'MCGM-77812345',
      'Belongs to': 'Parents',
    };
    final record = Record(
      id: 'p1',
      familyId: 'f1',
      category: 'property',
      subtype: 'Apartment',
      title: 'Worli flat',
      ownerUserId: 'u1',
      fields: [
        for (final k in values.keys)
          EncryptedField(
              fieldKey: k, ciphertext: '', nonce: '', wrappedDek: '',
              keyVersion: 1),
      ],
    );
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('[]', 200)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    )
      ..userId = 'u1'
      ..categories = [
        Category(
          id: 'property', name: 'Properties', icon: 'home', pillar: 'p',
          types: const ['Apartment'], fields: const ['Address / location'],
          actions: const [], related: const [],
        ),
      ]
      ..records = [record];

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: TijoriTheme.build(),
          home: RecordDetailScreen(record: record, preloadedValues: values),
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
        File('build/record_$name${wide ? '_wide' : ''}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await capture('1_top');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -620));
    await tester.pump(const Duration(seconds: 1));
    await capture('2_scrolled');
  });
}
