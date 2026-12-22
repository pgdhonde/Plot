import 'dart:typed_data';

/// The website can't draw PDFs yet (its PDF reader would have to be hosted
/// on the site, ADR-020 option 4), so PDFs show a type tile there.
Future<Uint8List?> pdfFirstPagePng(Uint8List bytes, {int size = 360}) async =>
    null;
