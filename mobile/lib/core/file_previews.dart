import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/attachment_models.dart';
import 'platform.dart';
import 'pdf_thumbnail_native.dart'
    if (dart.library.js_interop) 'pdf_thumbnail_web.dart';

/// Small previews of a record's photos and PDFs for the file grid.
///
/// Made on this device from the file after it has been opened, in memory
/// only: never written to storage and never sent anywhere. Kept while the
/// app is open and cleared on lock and sign-out ([clear]).
class FilePreviews {
  FilePreviews._();

  /// Files larger than this show a type tile: a preview would mean
  /// downloading the whole file every time the record opens.
  static const maxFileBytes = 10 * 1024 * 1024;

  /// Longest side of a preview, in pixels.
  static const size = 360;

  static const _maxEntries = 60;

  // Most recently used last. A null value: tried, no preview possible.
  static final LinkedHashMap<String, Uint8List?> _cache = LinkedHashMap();

  /// Whether [item] can get a preview here.
  static bool canPreview(AttachmentItem item) =>
      !item.isStream &&
      item.sizeBytes <= maxFileBytes &&
      (item.isImage || (item.isPdf && !AppPlatform.isWeb));

  static bool tried(String id) => _cache.containsKey(id);

  static Uint8List? get(String id) {
    if (!_cache.containsKey(id)) return null;
    final png = _cache.remove(id);
    _cache[id] = png;
    return png;
  }

  static void put(String id, Uint8List? png) {
    _cache.remove(id);
    _cache[id] = png;
    while (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  static void forget(String id) => _cache.remove(id);

  /// Drops every preview (lock, sign-out).
  static void clear() => _cache.clear();

  /// A small PNG of [bytes] (the opened file), or null.
  static Future<Uint8List?> make(AttachmentItem item, Uint8List bytes) async {
    try {
      if (item.isPdf) return await pdfFirstPagePng(bytes, size: size);
      if (item.isImage) return await _scaledImage(bytes);
    } catch (_) {
      // Not drawable here (damaged file, unsupported format): a type tile.
    }
    return null;
  }

  static Future<Uint8List?> _scaledImage(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final wide = descriptor.width >= descriptor.height;
    final codec = await descriptor.instantiateCodec(
      targetWidth: wide && descriptor.width > size ? size : null,
      targetHeight: !wide && descriptor.height > size ? size : null,
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final png =
            await frame.image.toByteData(format: ui.ImageByteFormat.png);
        return png?.buffer.asUint8List();
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
  }
}
