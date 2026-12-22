// File grid (file previews step 1): cards with previews made on the device,
// in memory only, for photos and PDFs up to 10 MB; type tiles otherwise.
import 'dart:typed_data';
import 'dart:ui' as ui;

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
import 'package:tijori/widgets/attachments_section.dart';

const _mb = 1024 * 1024;

AttachmentItem _file(
  String id,
  String name,
  String mime,
  int size, {
  String format = 'whole-v1',
  DateTime? at,
}) =>
    AttachmentItem(
      id: id,
      recordId: 'r1',
      name: name,
      kind: mime.startsWith('audio/') ? 'audio' : 'document',
      mimeType: mime,
      sizeBytes: size,
      createdAt: at ?? DateTime(2026, 12, 2),
      contentFormat: format,
    );

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 800, 600), Paint()..color = Colors.teal);
  final image = await recorder.endRecording().toImage(800, 600);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

class _State extends AppState {
  _State(this.files, this.content)
      : super(
          api: ApiClient(
            baseUrl: 'http://test',
            client: MockClient((_) async => http.Response('[]', 200)),
          ),
          crypto: CryptoService(),
          store: SecureStore(),
        );

  final List<AttachmentItem> files;
  final Uint8List content;
  final fetched = <String>[];
  final deleted = <String>[];

  @override
  Future<List<AttachmentItem>> loadAttachments(String recordId,
          {Record? record}) async =>
      files;

  @override
  Future<Uint8List> downloadAttachment(AttachmentItem item) async {
    fetched.add(item.id);
    return content;
  }

  @override
  Future<void> deleteAttachment(String attachmentId) async =>
      deleted.add(attachmentId);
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

Future<_State> _pump(WidgetTester tester, List<AttachmentItem> files,
    {Uint8List? content, double width = 400}) async {
  tester.view.physicalSize = Size(width, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _State(files, content ?? Uint8List(0));
  await tester.runAsync(() async {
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
    // Let the previews be fetched and drawn (real image decoding).
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    }
  });
  await tester.pump();
  return state;
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    FilePreviews.clear();
  });
  tearDown(() => AppPlatform.debugIsWeb = null);

  test('which files get a preview', () {
    AppPlatform.debugIsWeb = false;
    expect(FilePreviews.canPreview(_file('a', 'a.jpg', 'image/jpeg', _mb)),
        isTrue);
    expect(
        FilePreviews.canPreview(
            _file('b', 'b.pdf', 'application/pdf', 10 * _mb)),
        isTrue);
    // Over 10 MB, or stored in chunks: never downloaded just for a preview.
    expect(
        FilePreviews.canPreview(
            _file('c', 'c.pdf', 'application/pdf', 10 * _mb + 1)),
        isFalse);
    expect(
        FilePreviews.canPreview(_file('d', 'd.jpg', 'image/jpeg', 2 * _mb,
            format: 'stream-v1')),
        isFalse);
    expect(FilePreviews.canPreview(_file('e', 'e.m4a', 'audio/mp4', _mb)),
        isFalse);
    expect(FilePreviews.canPreview(_file('f', 'f.docx', wordMime, _mb)),
        isFalse);
    AppPlatform.debugIsWeb = true;
    // The website has no PDF reader yet; photos still preview.
    expect(
        FilePreviews.canPreview(_file('b', 'b.pdf', 'application/pdf', _mb)),
        isFalse);
    expect(FilePreviews.canPreview(_file('a', 'a.jpg', 'image/jpeg', _mb)),
        isTrue);
  });

  test('the cache keeps at most 60 previews and clears completely', () {
    for (var i = 0; i < 70; i++) {
      FilePreviews.put('f$i', Uint8List(1));
    }
    expect(FilePreviews.tried('f0'), isFalse);
    expect(FilePreviews.tried('f69'), isTrue);
    FilePreviews.clear();
    expect(FilePreviews.tried('f69'), isFalse);
  });

  test('locking drops every preview', () {
    FilePreviews.put('x', Uint8List(1));
    _State(const [], Uint8List(0)).lock();
    expect(FilePreviews.tried('x'), isFalse);
  });

  testWidgets('a small photo shows a preview made on the device',
      (tester) async {
    AppPlatform.debugIsWeb = false;
    final png = await tester.runAsync(_png);
    final state = await _pump(
        tester, [_file('p1', 'IMG_0412.jpg', 'image/png', 900 * 1024)],
        content: png);
    expect(state.fetched, ['p1']);
    expect(find.bySemanticsLabel('Preview of IMG_0412.jpg'), findsOneWidget);
    expect(find.text('IMG_0412.jpg'), findsOneWidget);
    expect(find.textContaining('900 KB · 2 Dec'), findsOneWidget);
  });

  testWidgets('large and chunked files show a type tile and are not fetched',
      (tester) async {
    AppPlatform.debugIsWeb = false;
    final state = await _pump(tester, [
      _file('l1', 'test_file.pdf', 'application/pdf', 67 * _mb,
          format: 'stream-v1'),
      _file('w1', 'Will.docx', wordMime, 200 * 1024),
      _file('v1', 'Voice note.m4a', 'audio/mp4', 40 * 1024),
    ]);
    expect(state.fetched, isEmpty);
    expect(find.text('PDF'), findsOneWidget);
    expect(find.text('WORD'), findsOneWidget);
    expect(find.text('VOICE'), findsOneWidget);
    expect(find.byIcon(Icons.download_for_offline_outlined), findsOneWidget);
    expect(find.textContaining('67.0 MB'), findsOneWidget);
  });

  testWidgets('a file that cannot be drawn falls back to its type tile',
      (tester) async {
    AppPlatform.debugIsWeb = false;
    final state = await _pump(
        tester, [_file('b1', 'broken.jpg', 'image/jpeg', 1024)],
        content: Uint8List.fromList([1, 2, 3]));
    expect(state.fetched, ['b1']);
    expect(find.text('PHOTO'), findsOneWidget);
    expect(FilePreviews.tried('b1'), isTrue);
    expect(FilePreviews.get('b1'), isNull);
  });

  testWidgets('Delete is in the card menu and removes the card',
      (tester) async {
    AppPlatform.debugIsWeb = false;
    final state =
        await _pump(tester, [_file('w1', 'Will.docx', wordMime, 1024)]);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(state.deleted, ['w1']);
    expect(find.text('Will.docx'), findsNothing);
  });

  testWidgets('two columns on a phone, four on a wide screen',
      (tester) async {
    AppPlatform.debugIsWeb = false;
    final files = [
      for (var i = 0; i < 4; i++) _file('w$i', 'f$i.docx', wordMime, 1024),
    ];
    await _pump(tester, files, width: 400);
    final narrow = tester.getSize(find.byKey(const ValueKey('file-card-w0')));
    expect(narrow.width, closeTo((400 - 10) / 2, 1));
    await _pump(tester, files, width: 1200);
    final wide = tester.getSize(find.byKey(const ValueKey('file-card-w0')));
    expect(wide.width, closeTo((1200 - 30) / 4, 1));
  });

  test('dates read "today", "2 Dec", or with the year when older', () {
    final now = DateTime(2026, 12, 22, 10);
    expect(FileCard.dateLabel(DateTime(2026, 12, 22, 8), now: now), 'today');
    expect(FileCard.dateLabel(DateTime(2026, 12, 2), now: now), '2 Dec');
    expect(FileCard.dateLabel(DateTime(2025, 3, 9), now: now), '9 Mar 2025');
  });
}
