// The progress panel for large files (over 10 MB, ADR-023): the wording of
// time left and the rough estimate, the panel's steps and retry message,
// Back not closing it, and the Share dialog's large-file note.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/transfer_progress.dart';
import 'package:tijori/models/attachment_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/partner_models.dart';
import 'package:tijori/screens/partner_share_screen.dart';
import 'package:tijori/widgets/attachment_picker.dart';
import 'package:tijori/widgets/transfer_panel.dart';

const _mb = 1 << 20;

PickedAttachment _picked(String name, int size) => PickedAttachment(
      bytes: Uint8List(0),
      name: name,
      mimeType: 'application/pdf',
      path: null,
      ownsPath: false,
      viaFilePicker: true,
      size: size,
      reader: () => const Stream.empty(),
    );

AttachmentItem _vaultFile(String name, int size) => AttachmentItem(
      id: 'a-$name',
      recordId: 'r1',
      name: name,
      kind: 'document',
      mimeType: 'application/pdf',
      sizeBytes: size,
      createdAt: DateTime(2026, 12, 1),
      contentFormat: 'stream-v1',
      chunkCount: (size / _mb).ceil(),
    );

PartnerShareSelection _selection(
    {List<PickedAttachment> newFiles = const [],
    List<AttachmentItem> vault = const []}) {
  final sel = PartnerShareSelection(category: 'property');
  sel.newFiles.addAll(newFiles);
  if (vault.isNotEmpty) {
    sel.records['r1'] = Record(
      id: 'r1',
      familyId: 'f1',
      category: 'property',
      subtype: '',
      title: 'Flat',
      ownerUserId: 'me',
      fields: [],
    );
    sel.files['r1'] = vault;
  }
  return sel;
}

/// A clock the test moves by hand.
class _Clock {
  DateTime t = DateTime(2027, 1, 2, 10);
  DateTime now() => t;
}

void main() {
  group('time left', () {
    test('too early to tell in the first 5 seconds', () {
      expect(timeLeftText(0.5, const Duration(seconds: 4)),
          'working out time left…');
      expect(timeLeftText(0, const Duration(minutes: 1)),
          'working out time left…');
    });

    test('from the speed so far', () {
      // 38% in 2 minutes: about 3 more.
      expect(timeLeftText(0.38, const Duration(minutes: 2)),
          'about 3 min left');
      expect(timeLeftText(0.9, const Duration(seconds: 90)),
          'less than a minute left');
      expect(timeLeftText(1, const Duration(seconds: 90)), 'almost done');
    });

    test('the rough estimate: 180 MB sent twice is about 10 minutes', () {
      expect(roughMinutes(2 * 180 * _mb), 10);
      expect(roughTimeText(2 * 180 * _mb), 'about 10 minutes');
      expect(roughTimeText(11 * _mb), 'about 1 minute');
      expect(roughMinutes(1), 1);
    });

    test('whole MB', () {
      expect(megabytes(0), 0);
      expect(megabytes(100), 1);
      expect(megabytes(180 * _mb), 180);
    });
  });

  group('progress', () {
    test('bytes, percent and time left; a piece ends a retry', () {
      final clock = _Clock();
      final p = TransferProgress(
          title: 't', steps: const [TransferStep('s')], keepOpen: 'k',
          clock: clock.now)
        ..startStep(0, totalBytes: 180 * _mb);
      clock.t = clock.t.add(const Duration(minutes: 2));
      // Half in 2 minutes: about 2 more.
      p.reportBytes(90 * _mb);
      expect(p.bytesLine, '90 of 180 MB · 50% · about 2 min left');
      p.retrying(8);
      expect(p.retryUntil, clock.t.add(const Duration(seconds: 8)));
      // No time left while waiting to try again.
      expect(p.bytesLine, '90 of 180 MB · 50%');
      p.reportBytes(91 * _mb);
      expect(p.retryUntil, isNull);
    });
  });

  group('the panel', () {
    Future<(TransferProgress, VoidCallback)> open(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          ctx = c;
          return const Scaffold(body: Text('share screen'));
        }),
      ));
      final p = TransferProgress(
        title: 'Sharing with Sharma & Co',
        steps: const [
          TransferStep('Saving to your vault',
              doneLabel: '180 MB, encrypted for your family'),
          TransferStep('Encrypting and sending to Sharma & Co'),
          TransferStep('Sharma & Co can open it', bytes: false),
        ],
        keepOpen: 'Keep Tijori open.',
      )..startStep(0, totalBytes: 180 * _mb);
      p.setFile('Sale deed.pdf · 180 MB');
      final close = showTransferPanel(ctx, p);
      await tester.pumpAndSettle();
      return (p, close);
    }

    testWidgets('shows each step, MB and the keep-open note', (tester) async {
      final (p, close) = await open(tester);
      expect(find.text('Sharing with Sharma & Co'), findsOneWidget);
      expect(find.text('Sale deed.pdf · 180 MB'), findsOneWidget);
      expect(find.text('Saving to your vault'), findsOneWidget);
      expect(find.text('Keep Tijori open.'), findsOneWidget);
      expect(find.textContaining('0 of 180 MB · 0%'), findsOneWidget);

      p.startStep(1, totalBytes: 180 * _mb);
      p.reportBytes(90 * _mb);
      await tester.pump();
      // The vault step is done and says so.
      expect(find.text('180 MB, encrypted for your family'), findsOneWidget);
      expect(find.textContaining('90 of 180 MB · 50%'), findsOneWidget);
      close();
      await tester.pumpAndSettle();
    });

    testWidgets('a weak signal says it is trying again', (tester) async {
      final (p, close) = await open(tester);
      p.retrying(8);
      await tester.pump();
      expect(find.byKey(const ValueKey('transfer-retry')), findsOneWidget);
      expect(find.textContaining('Trying again in 8 s'), findsOneWidget);
      p.reportBytes(10 * _mb);
      await tester.pump();
      expect(find.byKey(const ValueKey('transfer-retry')), findsNothing);
      close();
      await tester.pumpAndSettle();
    });

    testWidgets('Back does not close it; closing it does', (tester) async {
      final (_, close) = await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-panel')), findsOneWidget);
      // Tapping outside doesn't close it either.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-panel')), findsOneWidget);
      close();
      close(); // safe twice
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-panel')), findsNothing);
      expect(find.text('share screen'), findsOneWidget);
    });
  });

  group('the Share dialog note', () {
    String? note(PartnerShareSelection sel, {bool acceptsStream = true}) {
      final w = largeShareNotice(sel, 'Sharma & Co',
          acceptsStream: acceptsStream);
      if (w == null) return null;
      final texts = <String>[];
      void walk(Widget w) {
        if (w is Text) texts.add(w.data!);
        if (w is Container && w.child != null) walk(w.child!);
        if (w is Column) w.children.forEach(walk);
      }

      walk(w);
      return texts.join('\n');
    }

    test('none for small files, or a firm that cannot take large ones', () {
      expect(note(_selection(vault: [_vaultFile('a.pdf', 2 * _mb)])), isNull);
      expect(
          note(_selection(newFiles: [_picked('deed.pdf', 180 * _mb)]),
              acceptsStream: false),
          isNull);
    });

    test('a new file goes twice', () {
      expect(note(_selection(newFiles: [_picked('deed.pdf', 180 * _mb)])),
          "Large file: deed.pdf (180 MB)\nIt's encrypted on this phone and "
          'sent twice: first to your vault, then to Sharma & Co. This can '
          'take about 10 minutes on mobile data. Keep Tijori open until it '
          'finishes.');
    });

    test('a vault file goes once', () {
      expect(note(_selection(vault: [_vaultFile('deed.pdf', 180 * _mb)])),
          "Large file: deed.pdf (180 MB)\nIt's opened from your vault, "
          'encrypted again on this phone and sent to Sharma & Co. This can '
          'take about 5 minutes on mobile data. Keep Tijori open until it '
          'finishes.');
    });

    test('several files', () {
      final text = note(_selection(
          newFiles: [_picked('a.pdf', 100 * _mb)],
          vault: [_vaultFile('b.pdf', 50 * _mb)]))!;
      expect(text, startsWith('Large files: 2 (150 MB)\nNew files are saved'));
    });
  });

  group('share steps', () {
    test('a new file: vault, then the firm', () {
      final f = _picked('deed.pdf', 100 * _mb);
      final p = PartnerShareProgress.of(_selection(newFiles: [f]), 'Sharma',
          acceptsStream: true)!;
      expect([for (final s in p.panel.steps) s.label], [
        'Saving to your vault',
        'Encrypting and sending to Sharma',
        'Sharma can open it',
      ]);
      p.savingToVault(f, 0.5);
      expect(p.panel.step, 0);
      expect(p.panel.doneBytes, 50 * _mb);

      final input = PartnerShareFileInput.chunked(
          name: 'deed.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 100 * _mb,
          read: (_) async {});
      p.startSending([
        const PartnerShareFileInput(
            name: 'small.pdf', mimeType: 'application/pdf', bytes: [1]),
        input,
      ]);
      expect(p.panel.step, 1);
      expect(p.panel.totalBytes, 100 * _mb);
      p.sending(input, 0.25);
      expect(p.panel.doneBytes, 25 * _mb);
    });

    test('a vault file only: one sending step', () {
      final p = PartnerShareProgress.of(
          _selection(vault: [_vaultFile('deed.pdf', 100 * _mb)]), 'Sharma',
          acceptsStream: true)!;
      expect([for (final s in p.panel.steps) s.label], [
        'Opening from your vault and sending to Sharma',
        'Sharma can open it',
      ]);
    });

    test('no panel without a large file', () {
      expect(
          PartnerShareProgress.of(
              _selection(vault: [_vaultFile('a.pdf', _mb)]), 'Sharma',
              acceptsStream: true),
          isNull);
    });
  });
}
