import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

/// The first page of a PDF as a small PNG, drawn on this device from the
/// opened file in memory (pdfium reads the bytes directly; nothing is
/// written to storage). Null if it can't be drawn.
Future<Uint8List?> pdfFirstPagePng(Uint8List bytes, {int size = 360}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openData(bytes, sourceName: 'tijori-preview');
  try {
    if (doc.pages.isEmpty) return null;
    final page = doc.pages.first;
    final scale =
        size / (page.width > page.height ? page.width : page.height);
    final rendered = await page.render(
      fullWidth: page.width * scale,
      fullHeight: page.height * scale,
      backgroundColor: 0xffffffff,
    );
    if (rendered == null) return null;
    final ui.Image image;
    try {
      image = await rendered.createImage();
    } finally {
      rendered.dispose();
    }
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return png?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    await doc.dispose();
  }
}
