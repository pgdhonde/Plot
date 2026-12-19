import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../core/app_lock.dart';
import '../core/file_checks.dart';
import '../models/attachment_models.dart';

/// A file the user picked, read into memory.
///
/// [path] is set when the file exists on disk (needed for text recognition).
/// Call [discard] once it has been encrypted and uploaded: it deletes the
/// plaintext copies the pickers (or this app) left in the cache.
///
/// A large file (over 10 MB, only where chunked files are on, ADR-023) is
/// not read into memory: [bytes] is empty and [openStream] reads it in
/// pieces.
class PickedAttachment {
  PickedAttachment({
    required this.bytes,
    required this.name,
    required this.mimeType,
    required this.path,
    required this.ownsPath,
    required this.viaFilePicker,
    int? size,
    Stream<List<int>> Function()? reader,
  })  : size = size ?? bytes.length,
        _reader = reader;

  final Uint8List bytes;

  /// The file's length in bytes.
  final int size;
  final Stream<List<int>> Function()? _reader;

  /// True when only [openStream] has the content (a large file).
  bool get isLarge => _reader != null;

  /// Reads the file from the start, in pieces.
  Stream<List<int>> openStream() => _reader?.call() ?? Stream.value(bytes);

  final String name;
  final String mimeType;
  final String? path;

  /// True when [path] is a cache copy made for us (camera, gallery or an OCR
  /// copy), never the user's original file — only then is it deleted.
  final bool ownsPath;
  final bool viaFilePicker;

  bool get isImage => mimeType.startsWith('image/');

  /// A voice note recorded in the app.
  bool get isAudio => mimeType.startsWith('audio/');

  /// How the file is labelled once attached.
  String get kind => isAudio ? 'audio' : (isImage ? 'photo' : 'document');

  Future<void> discard() async {
    try {
      if (viaFilePicker && _isMobile) {
        await FilePicker.clearTemporaryFiles();
      }
      if (ownsPath && path != null) {
        final file = File(path!);
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
      // Best effort: the OS also clears the cache directory.
    }
  }
}

bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Asks where to take the file from and returns it, or null if cancelled.
/// Shows a message and returns null for unsupported or oversized files.
Future<PickedAttachment?> pickAttachment(
  BuildContext context, {
  String title = 'Add a file',
  bool imagesOnly = false,
  // Scanning reads photos and PDFs only, so it doesn't offer other files.
  bool forScanning = false,
  // Up to 200 MB where chunked files are on (ADR-023); 10 MB elsewhere.
  int maxBytes = attachmentMaxBytes,
}) async {
  final limitLabel = '${maxBytes ~/ (1024 * 1024)} MB';
  const scanExtensions = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'pdf'];
  final source = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ),
          if (_isMobile)
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
          if (_isMobile)
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from photos'),
              onTap: () => Navigator.pop(ctx, 'gallery'),
            ),
          ListTile(
            leading: const Icon(Icons.folder_open_outlined),
            title: Text(imagesOnly
                ? 'Choose an image file'
                : forScanning
                    ? 'Choose an image or PDF'
                    : 'Choose a file (photo, PDF, Word, Excel, PowerPoint, CSV, text)'),
            onTap: () => Navigator.pop(ctx, 'file'),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;

  void tell(String message) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  PickedAttachment? picked;
  if (source == 'file') {
    // Pickers take Tijori to the background; that shouldn't lock it.
    final file = await OutsideApp.run(() => FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: imagesOnly
              ? const ['jpg', 'jpeg', 'png', 'webp', 'heic']
              : forScanning
                  ? scanExtensions
                  : pickableExtensions,
        ));
    if (file == null) return null;
    Future<void> clearPickerCopy() async {
      if (_isMobile) {
        try {
          await FilePicker.clearTemporaryFiles();
        } catch (_) {}
      }
    }

    final length = await file.length() ?? 0;
    if (length > maxBytes) {
      await clearPickerCopy();
      tell('Files must be $limitLabel or smaller');
      return null;
    }
    final mimeType = attachmentMimeType(file.name);
    if (length > attachmentMaxBytes) {
      // A large file (ADR-023) is never read whole. Office and text files
      // can only be checked whole (ADR-020), so above that size only photos,
      // PDFs and voice notes are taken.
      final checkedWithoutReading = mimeType != null &&
          (mimeType.startsWith('image/') ||
              mimeType == 'application/pdf' ||
              mimeType.startsWith('audio/'));
      final allowedHere = checkedWithoutReading &&
          (imagesOnly
              ? mimeType.startsWith('image/')
              : !forScanning);
      if (!allowedHere) {
        await clearPickerCopy();
        tell(checkedWithoutReading
            ? 'Files must be 10 MB or smaller'
            : 'Over 10 MB, only photos and PDFs can be attached');
        return null;
      }
      return PickedAttachment(
        bytes: Uint8List(0),
        name: file.name,
        mimeType: mimeType,
        path: file.path,
        ownsPath: false,
        viaFilePicker: true,
        size: length,
        reader: file.readAsByteStream,
      );
    }
    final bytes = await file.readAsBytes();
    // Checked here, before encryption: the server can't see the content
    // (ADR-020). Old Office formats and macros get an explanation.
    final problem = attachmentProblem(file.name, bytes);
    final mime = mimeType;
    final allowedHere = mime != null &&
        (imagesOnly
            ? mime.startsWith('image/')
            : !forScanning || mime.startsWith('image/') || mime == 'application/pdf');
    if (problem != null || !allowedHere) {
      await clearPickerCopy();
      tell(problem ?? "This kind of file can't be attached");
      return null;
    }

    // Android often hands back a content:// link with no file path, but text
    // recognition needs a file. Make a private cache copy (deleted on discard).
    var path = file.path;
    var ownsPath = false;
    if (path == null && mime.startsWith('image/') && _isMobile) {
      final copy = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'tijori_scan_${DateTime.now().microsecondsSinceEpoch}.${file.extension ?? 'jpg'}',
      );
      await copy.writeAsBytes(bytes, flush: true);
      path = copy.path;
      ownsPath = true;
    }
    picked = PickedAttachment(
      bytes: bytes,
      name: file.name,
      mimeType: mime,
      path: path,
      ownsPath: ownsPath,
      viaFilePicker: true,
    );
  } else {
    // Downscaled: plenty for reading a bill, and keeps uploads small.
    final image = await OutsideApp.run(() => ImagePicker().pickImage(
          source:
              source == 'camera' ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 2400,
          maxHeight: 2400,
          imageQuality: 85,
        ));
    if (image == null) return null;
    final name = image.name;
    picked = PickedAttachment(
      bytes: await image.readAsBytes(),
      name: name,
      mimeType: attachmentMimeType(name) ?? 'image/jpeg',
      path: image.path,
      // image_picker always writes its own cache copy on mobile.
      ownsPath: true,
      viaFilePicker: false,
    );
  }

  if (picked.bytes.length > attachmentMaxBytes) {
    await picked.discard();
    tell('Files must be 10 MB or smaller');
    return null;
  }
  return picked;
}
