import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_lock.dart';
import '../core/file_checks.dart';
import '../core/platform.dart';
import '../models/attachment_models.dart';
import '../theme.dart';

/// The icon for a file of [mimeType].
IconData attachmentIcon(String mimeType) {
  if (mimeType.startsWith('audio/')) return Icons.graphic_eq;
  if (mimeType.startsWith('image/')) return Icons.image_outlined;
  if (mimeType == 'application/pdf') return Icons.picture_as_pdf_outlined;
  return switch (mimeType) {
    wordMime => Icons.description_outlined,
    excelMime => Icons.table_chart_outlined,
    powerPointMime => Icons.slideshow_outlined,
    'text/csv' => Icons.grid_on_outlined,
    'text/plain' => Icons.notes_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

/// Text shown at most, so a large file doesn't stall the screen.
const _maxShownChars = 200000;

/// A CSV or text file, read-only, inside Tijori (ADR-020). Not selectable:
/// shared files stay view-only.
class TextFileView extends StatelessWidget {
  const TextFileView({super.key, required this.bytes, this.dark = false});

  final Uint8List bytes;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final text = decodeTextFile(bytes);
    final colour = dark ? Colors.white : TijoriTheme.ink;
    if (text == null) {
      return Center(
        child: Text("This file can't be shown.", style: TextStyle(color: colour)),
      );
    }
    final cut = text.length > _maxShownChars;
    return Scrollbar(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cut ? text.substring(0, _maxShownChars) : text,
                style: TextStyle(
                    fontFamily: 'monospace', fontSize: 13, color: colour),
              ),
              if (cut)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('Only the start of this file is shown.',
                      style: TextStyle(color: colour.withValues(alpha: 0.7))),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A page showing a CSV or text file (the owner's own files).
class TextFilePage extends StatelessWidget {
  const TextFilePage({super.key, required this.title, required this.bytes});

  final String title;
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
      body: TextFileView(bytes: bytes),
    );
  }
}

/// Hands a decrypted file to another app on the phone, or downloads it on
/// the web. Returns false when nothing could open it.
Future<bool> openOutsideTijori({
  required String name,
  required String mimeType,
  required Uint8List bytes,
}) async {
  if (AppPlatform.isWeb) {
    await OutsideApp.run(() => FilePicker.saveFile(
          fileName: name,
          bytes: bytes,
          mimeType: mimeType,
        ));
    return true;
  }
  // The system viewer needs a file. The decrypted copy lives in a private
  // temp folder and is wiped on the next visit.
  final file = await _openedFile(name);
  await file.writeAsBytes(bytes, flush: true);
  final result = await OpenFilex.open(file.path, type: mimeType);
  return result.type == ResultType.done;
}

/// Phones only: a chunked file (ADR-023) for another app. [download] hands
/// over the opened pieces in order and throws if any chunk fails; they go to
/// a ".part" file in the private temp folder, which becomes the real file
/// (and opens) only after the last chunk checked out. On failure it is
/// deleted and the error passed on.
Future<bool> openStreamOutsideTijori({
  required String name,
  required String mimeType,
  required Future<void> Function(Future<void> Function(Uint8List piece) sink)
      download,
}) async {
  final file = await _openedFile(name);
  final part = File('${file.path}.part');
  final out = part.openWrite();
  try {
    await download((piece) async => out.add(piece));
    await out.flush();
    await out.close();
  } catch (_) {
    try {
      await out.close();
    } catch (_) {}
    if (await part.exists()) await part.delete();
    rethrow;
  }
  if (await file.exists()) await file.delete();
  await part.rename(file.path);
  final result = await OpenFilex.open(file.path, type: mimeType);
  return result.type == ResultType.done;
}

/// The warning before a shared Word, Excel or PowerPoint file leaves Tijori
/// (ADR-020). True when the person chose to go ahead.
Future<bool> confirmOpenOutside(BuildContext context) async {
  final web = AppPlatform.isWeb;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('open-outside-warning'),
      title: Text(web ? 'Download this file?' : 'Open in another app?'),
      content: Text(web ? sharedOfficeDownloadWarning : sharedOfficeOpenWarning),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(web ? 'Download' : 'Open')),
      ],
    ),
  );
  return ok == true;
}

const sharedOfficeOpenWarning =
    "Tijori can't show Word, Excel or PowerPoint files itself, so this file "
    "will open in another app on your phone. Once it's there, Tijori can't "
    'stop it from being saved, copied or forwarded.';

const sharedOfficeDownloadWarning =
    "Tijori can't show Word, Excel or PowerPoint files itself, so this file "
    "will be downloaded to your computer. Once it's there, Tijori can't stop "
    'it from being saved, copied or forwarded.';

/// The warning before an owner's PDF downloads on the website (ADR-020
/// amendment 1). True when the person chose to go ahead.
Future<bool> confirmPdfDownload(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('pdf-download-warning'),
      title: const Text('Download this file?'),
      content: const Text(pdfDownloadWarning),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Download')),
      ],
    ),
  );
  return ok == true;
}

const pdfDownloadWarning =
    "Tijori can't show PDFs on the website, so this file will be downloaded "
    "to your computer without encryption. Once it's there, Tijori can't "
    'protect it or stop it from being copied, synced or forwarded. Avoid '
    'downloading on a shared or public computer.';

/// Shown to the owner in the share sheet when Office files are ticked.
const shareOfficeNote =
    'People you share with can open Word, Excel and PowerPoint files in other '
    "apps, where Tijori can't stop them from being saved or forwarded. "
    "Untick any you'd rather not share.";

Future<Directory> _openedDir() async {
  final temp = await getTemporaryDirectory();
  return Directory('${temp.path}${Platform.pathSeparator}tijori_opened');
}

Future<File> _openedFile(String name) async {
  final dir = await _openedDir();
  await dir.create(recursive: true);
  final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
  return File('${dir.path}${Platform.pathSeparator}$safe');
}

/// Deletes decrypted copies made for the system viewer.
Future<void> clearOpenedAttachments() async {
  if (AppPlatform.isWeb) return;
  try {
    final dir = await _openedDir();
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (_) {
    // Best effort.
  }
}
