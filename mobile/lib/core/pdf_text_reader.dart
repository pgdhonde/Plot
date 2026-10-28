import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import 'ocr_text.dart';
import 'text_recognition_service.dart';

/// Reads the text of a PDF on this device (ADR-002). Nothing is uploaded.
///
/// Digital PDFs (bank statements, e-policies, e-bills) carry their own text,
/// which is read directly. Scanned PDFs are only pictures of pages: each page
/// is drawn to an image and read with [TextRecognitionService], through a
/// private temporary file that is deleted as soon as it has been read.
class PdfTextReader {
  PdfTextReader({TextRecognitionService? ocr})
      : _ocr = ocr ?? TextRecognitionService();

  final TextRecognitionService _ocr;

  /// Bills, policies and deeds put their key details on the first pages.
  static const maxPages = 4;

  /// Longest side of a page drawn for OCR, in pixels (about 200 dpi on A4).
  static const _renderSize = 2400;

  Future<String> read(Uint8List bytes) async {
    await pdfrxFlutterInitialize();
    final doc = await PdfDocument.openData(bytes, sourceName: 'tijori-import');
    try {
      final pages = doc.pages.take(maxPages).toList();
      final text = [
        for (final page in pages) (await page.loadStructuredText()).fullText,
      ].join('\n');
      if (hasReadableText(text) || !_ocr.isSupported) {
        return normalizeDigits(text);
      }
      return [for (final page in pages) await _ocrPage(page)].join('\n');
    } finally {
      await doc.dispose();
    }
  }

  Future<String> _ocrPage(PdfPage page) async {
    final scale = _renderSize /
        (page.width > page.height ? page.width : page.height);
    final rendered = await page.render(
      fullWidth: page.width * scale,
      fullHeight: page.height * scale,
      backgroundColor: 0xffffffff,
    );
    if (rendered == null) return '';
    final ui.Image image;
    try {
      image = await rendered.createImage();
    } finally {
      rendered.dispose();
    }
    final ByteData? png;
    try {
      png = await image.toByteData(format: ui.ImageByteFormat.png);
    } finally {
      image.dispose();
    }
    if (png == null) return '';

    // The OCR engines take a file path. The app's own cache directory is not
    // readable by other apps; the file lives only while it is being read.
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}${Platform.pathSeparator}'
      'tijori_pdf_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    try {
      await file.writeAsBytes(png.buffer.asUint8List(), flush: true);
      return await _ocr.recognize(file.path);
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Best effort: the OS also clears the cache directory.
      }
    }
  }
}

/// True if a PDF's own text is worth parsing. A scanned PDF has none, or only
/// a few stray characters from a stamp or footer.
bool hasReadableText(String text) =>
    RegExp(r'[A-Za-z0-9ऀ-ॿ]').allMatches(text).length >= 40;
