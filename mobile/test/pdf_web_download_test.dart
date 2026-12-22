// ADR-020 amendment 1: on the website an owner can download their own PDFs,
// after a warning. Shared PDFs stay view-only (phone app only).
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/file_previews.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/attachment_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/attachment_view.dart';
import 'package:tijori/widgets/attachments_section.dart';
import 'package:tijori/widgets/shared_files.dart';

AttachmentItem _pdf() => AttachmentItem(
      id: 'a1',
      recordId: 'r1',
      name: 'itr.pdf',
      kind: 'document',
      mimeType: 'application/pdf',
      sizeBytes: 2048,
      createdAt: DateTime(2026, 12, 10),
    );

/// Lists one PDF and counts downloads, with no keys or server needed.
class _OwnerState extends AppState {
  _OwnerState()
      : super(
          api: ApiClient(
            baseUrl: 'http://test',
            client: MockClient((_) async => http.Response('[]', 200)),
          ),
          crypto: CryptoService(),
          store: SecureStore(),
        );

  int downloads = 0;

  @override
  Future<List<AttachmentItem>> loadAttachments(String recordId,
          {Record? record}) async =>
      [_pdf()];

  @override
  Future<Uint8List> downloadAttachment(AttachmentItem item) async {
    downloads++;
    throw StateError('no file in this test');
  }
}

Record _record() => Record(
      id: 'r1',
      familyId: 'f1',
      category: 'tax',
      subtype: '',
      title: 'ITR',
      ownerUserId: 'u1',
      fields: const [],
    );

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    FilePreviews.clear();
  });
  tearDown(() => AppPlatform.debugIsWeb = null);

  Future<_OwnerState> pumpOwner(WidgetTester tester) async {
    final state = _OwnerState();
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: SingleChildScrollView(
              child: AttachmentsSection(record: _record())),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return state;
  }

  testWidgets('web: an owner\'s PDF warns first; Cancel downloads nothing',
      (tester) async {
    AppPlatform.debugIsWeb = true;
    final state = await pumpOwner(tester);
    await tester.tap(find.text('itr.pdf'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pdf-download-warning')), findsOneWidget);
    expect(find.text('Download this file?'), findsOneWidget);
    expect(find.text(pdfDownloadWarning), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(state.downloads, 0);
  });

  testWidgets('web: Download goes ahead and fetches the file', (tester) async {
    AppPlatform.debugIsWeb = true;
    final state = await pumpOwner(tester);
    await tester.tap(find.text('itr.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Download'));
    await tester.pumpAndSettle();
    expect(state.downloads, 1);
  });

  testWidgets('phone: an owner\'s PDF opens with no warning', (tester) async {
    AppPlatform.debugIsWeb = false;
    final state = await pumpOwner(tester);
    // The grid has already fetched it once to draw its preview.
    final before = state.downloads;
    await tester.tap(find.text('itr.pdf'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pdf-download-warning')), findsNothing);
    expect(state.downloads, before + 1);
  });

  testWidgets('web: a shared PDF gets no download warning', (tester) async {
    AppPlatform.debugIsWeb = true;
    final state = _OwnerState();
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openSharedFile(context, _pdf()),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pdf-download-warning')), findsNothing);
    expect(find.text('Download this file?'), findsNothing);
  });

  test('a PDF is recognised as a PDF, not an Office file', () {
    expect(_pdf().isPdf, isTrue);
    expect(_pdf().isOffice, isFalse);
  });
}
