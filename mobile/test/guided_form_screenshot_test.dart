// Renders the guided "add a record" steps to build/guided_*.png with real
// fonts, for a visual check. Skipped unless TIJORI_FONTS points at Flutter's
// material_fonts (see new_look_screenshot_test.dart).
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
import 'package:tijori/screens/add_record_screen.dart';
import 'package:tijori/screens/edit_record_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/guided_form.dart';

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await loader.load();
}

final _loans = Category(
  id: 'loans',
  name: 'Loans & liabilities',
  icon: 'file-minus',
  pillar: 'Wealth & assets',
  types: const ['Home loan', 'Personal loan', 'Vehicle loan', 'Gold loan'],
  fields: const [
    'Lender', 'Loan reference', 'Outstanding amount', 'Monthly instalment',
    'Next due date', 'Interest rate', 'Maturity date',
  ],
  moreFields: const [
    'Loan amount', 'Loan status', 'Start date', 'EMI deduction date',
    'Lender mobile number', 'Guarantor', 'Lender address', 'Pin code',
    'Guidance after death',
  ],
  actions: const [],
  related: const [],
);

void main() {
  final fonts = Platform.environment['TIJORI_FONTS'];

  testWidgets('look: guided add form', skip: fonts == null, (tester) async {
    await tester.runAsync(() async {
      await _font('Roboto', [
        '$fonts/roboto-regular.ttf',
        '$fonts/roboto-medium.ttf',
        '$fonts/roboto-bold.ttf',
      ]);
      await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);

    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )..displayName = 'Pournima Dhonde';
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: TijoriTheme.build(),
          home: AddRecordScreen(category: _loans),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/guided_$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
      expect(tester.takeException(), isNull);
    }

    Future<void> next() async {
      await tester.tap(find.byWidgetPredicate((w) =>
          w is Text && (w.data == 'Next' || w.data == 'Skip for now')));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.widgetWithText(ChoiceChip, 'Home loan'));
    await shot('1_kind');
    await next();
    await tester.enterText(
        find.widgetWithText(TextField, 'Lender'), 'HDFC Bank');
    await shot('2_key');
    await next();
    await tester.enterText(
        find.widgetWithText(TextField, 'Outstanding amount'), '38,20,000');
    await shot('3_money');
    for (var i = 0; i < 5; i++) {
      await next();
    }
    await shot('8_files');
    await next();
    await shot('9_review');

    // The celebration after saving.
    showSavedCelebration(
      tester.element(find.text('Ready to save?')),
      name: 'Home loan',
      score: 46,
      later: const ['Loan reference', 'Next due date', 'Maturity date'],
    );
    await shot('10_saved');
  });

  testWidgets('look: guided edit form', skip: fonts == null, (tester) async {
    await tester.runAsync(() async {
      await _font('Roboto', [
        '$fonts/roboto-regular.ttf',
        '$fonts/roboto-medium.ttf',
        '$fonts/roboto-bold.ttf',
      ]);
      await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);

    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    )..categories = [_loans];
    final record = Record(
      id: 'r1',
      familyId: 'f1',
      category: 'loans',
      subtype: 'Home loan',
      title: 'Pune flat loan',
      ownerUserId: 'u1',
      fields: const [],
    );
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: TijoriTheme.build(),
          home: EditRecordScreen(record: record, values: const {
            'Lender': 'HDFC Bank',
            'Outstanding amount': '38,20,000',
            'Loan reference': '650012345678',
          }),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> shot(String name) async {
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/guided_edit_$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
      expect(tester.takeException(), isNull);
    }

    await shot('1_start');
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, '38,20,000'), '35,10,000');
    await shot('2_money');
    while (find.text("What's changing").evaluate().isEmpty) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }
    await shot('3_review');
  });
}
