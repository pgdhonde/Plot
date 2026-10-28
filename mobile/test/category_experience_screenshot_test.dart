// Renders the Property, Pets and Investments record pages to
// build/experience_*.png with real fonts, for a visual check against the
// category prototype. Skipped unless TIJORI_FONTS points at Flutter's
// material_fonts (see new_look_screenshot_test.dart). TIJORI_WIDE=1
// renders a desktop-width window instead of a phone.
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

Category _cat(String id, String name, String icon, List<String> fields) =>
    Category(
      id: id,
      name: name,
      icon: icon,
      pillar: 'p',
      types: const [],
      fields: fields,
      actions: const [],
      related: const [],
    );

final _pages = <String, (Category, String, String, Map<String, String>)>{
  'property': (
    _cat('property', 'Properties', 'home',
        ['Address / location', 'Estimated value', 'Ownership status']),
    'Wakad apartment',
    'Apartment',
    {
      'Address / location': 'B-1203, Wakad, Pune',
      'Estimated value': '85 lakh',
      'Expected monthly rent': '30,000',
      'Purchase price': '40 lakh',
      'Acquisition date': '12 Mar 2009',
      'Papers verified': 'Sale deed, Index II, Society share certificate',
    }
  ),
  'pets': (
    _cat('pets', 'Pets & care', 'paw',
        ['Pet name', 'Veterinarian', 'Next vaccination', 'Backup caregiver']),
    'Bruno',
    'Dog',
    {
      'Pet name': 'Bruno',
      'Breed / species': 'Golden Retriever',
      'Date of birth': '10 Jan 2021',
      'Favourite things': 'his blue ball',
      'Veterinarian': 'Dr. Meera',
      'Next vaccination': '18 Nov 2026',
      'Daily routine': '7 AM walk · ball after lunch · 6 PM stroll',
      'Memories': '22 Oct 2026 — The first day home',
    }
  ),
  'investments': (
    _cat('investments', 'Investments', 'trending-up',
        ['Institution / platform', 'Current value', 'Nominee']),
    'Education fund',
    'Mutual funds',
    {
      'Institution / platform': 'Zerodha Coin',
      'Current value': '12,40,000',
      'Invested amount': '10 lakh',
      'Use of money': "Riya's education",
      'Goal target amount': '20 lakh',
      'Nominations verified': 'Nominee registered with the platform',
    }
  ),
};

void main() {
  final fonts = Platform.environment['TIJORI_FONTS'];
  final wide = Platform.environment['TIJORI_WIDE'] == '1';

  for (final page in _pages.entries) {
    testWidgets('look: ${page.key} page', skip: fonts == null,
        (tester) async {
      await tester.runAsync(() async {
        await _font('Roboto', [
          '$fonts/roboto-regular.ttf',
          '$fonts/roboto-medium.ttf',
          '$fonts/roboto-bold.ttf',
        ]);
        await _font('serif', ['$fonts/roboto-light.ttf']);
        await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
      });
      // Tall canvas so the whole page fits in one image.
      tester.view.physicalSize =
          wide ? const Size(1600, 3600) : const Size(1080, 11000);
      tester.view.devicePixelRatio = wide ? 1 : 2.6;
      addTearDown(tester.view.reset);

      final (category, title, subtype, values) = page.value;
      final record = Record(
        id: 'r1',
        familyId: 'f1',
        category: category.id,
        subtype: subtype,
        title: title,
        ownerUserId: 'u1',
        fields: [
          for (final k in values.keys)
            EncryptedField(
                fieldKey: k,
                ciphertext: '',
                nonce: '',
                wrappedDek: '',
                keyVersion: 1),
        ],
      );
      final state = AppState(
        api: ApiClient(baseUrl: 'http://test'),
        crypto: CryptoService(),
        store: SecureStore(),
      )
        ..userId = 'u1'
        ..categories = [category]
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
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/experience_${page.key}${wide ? '_wide' : ''}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
      expect(tester.takeException(), isNull);
    });
  }
}
