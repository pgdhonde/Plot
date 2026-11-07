/// A shared PDF, view only (ADR-013): drawn on the device in the apps; on
/// the website a message instead (see pdf_pages_web.dart).
library;

export 'pdf_pages_native.dart'
    if (dart.library.js_interop) 'pdf_pages_web.dart';
