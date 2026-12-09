// ADR-020: a shared Word, Excel or PowerPoint file warns before it leaves
// Tijori; CSV and text are shown inside Tijori.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/attachment_models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/attachment_view.dart';
import 'package:tijori/widgets/shared_files.dart';

AttachmentItem _item(String name, String mime) => AttachmentItem(
      id: 'a1',
      recordId: 'r1',
      name: name,
      kind: 'document',
      mimeType: mime,
      sizeBytes: 2048,
      createdAt: DateTime(2026, 12, 9),
    );

void main() {
  late List<http.Request> requests;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
  });
  tearDown(() => AppPlatform.debugIsWeb = null);

  Future<void> pump(WidgetTester tester, AttachmentItem item) async {
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          requests.add(r);
          return http.Response('{"detail":"not found"}', 404);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openSharedFile(context, item),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
  }

  testWidgets('a shared Word file warns first; Cancel fetches nothing',
      (tester) async {
    await pump(tester, _item('lease.docx', wordMime));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-outside-warning')), findsOneWidget);
    expect(find.text('Open in another app?'), findsOneWidget);
    expect(find.text(sharedOfficeOpenWarning), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    // It never tried to fetch the file.
    expect(find.text('Could not open the file'), findsNothing);
  });

  testWidgets('on the website it says it will download', (tester) async {
    AppPlatform.debugIsWeb = true;
    await pump(tester, _item('budget.xlsx', excelMime));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Download this file?'), findsOneWidget);
    expect(find.text(sharedOfficeDownloadWarning), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Download'), findsOneWidget);
  });

  testWidgets('Open goes ahead and fetches the file', (tester) async {
    await pump(tester, _item('plan.pptx', powerPointMime));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Open'));
    await tester.pumpAndSettle();
    // No keys in this test, so the fetch fails — but it was attempted.
    expect(find.text('Could not open the file'), findsOneWidget);
  });

  testWidgets('CSV and text open with no warning', (tester) async {
    await pump(tester, _item('bank.csv', 'text/csv'));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('open-outside-warning')), findsNothing);
    expect(find.text('Could not open the file'), findsOneWidget);
  });

  testWidgets('a text file is shown inside Tijori', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextFileView(
            bytes: Uint8List.fromList(utf8.encode('date,amount\n1 Dec,500'))),
      ),
    ));
    expect(find.textContaining('1 Dec,500'), findsOneWidget);
  });

  test('icons by type', () {
    expect(attachmentIcon(wordMime), Icons.description_outlined);
    expect(attachmentIcon(excelMime), Icons.table_chart_outlined);
    expect(attachmentIcon(powerPointMime), Icons.slideshow_outlined);
    expect(attachmentIcon('text/csv'), Icons.grid_on_outlined);
    expect(attachmentIcon('application/pdf'), Icons.picture_as_pdf_outlined);
    expect(attachmentIcon('image/png'), Icons.image_outlined);
  });
}
