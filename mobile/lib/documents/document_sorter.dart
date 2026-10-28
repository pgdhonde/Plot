/// Works out what a document is from its text and reads its details — all
/// on the device. Nothing here touches the network.
library;

import 'dart:isolate';
import 'dart:math' as math;

import '../core/ocr_text.dart';
import 'document_kinds.dart';

/// How sure the sorter is.
enum SortConfidence { high, medium, low }

class SortResult {
  const SortResult({
    required this.kind,
    required this.confidence,
    required this.values,
    required this.subtype,
    required this.alternatives,
  });

  /// The best match; null when nothing matched well enough.
  final DocumentKind? kind;
  final SortConfidence confidence;

  /// Details read for [kind]'s category.
  final Map<String, String> values;

  /// The kind within the category (e.g. "Home loan"), if known.
  final String? subtype;

  /// Other likely kinds, best first, for "Not right? Change".
  final List<DocumentKind> alternatives;

  bool get recognised => kind != null;
}

class DocumentSorter {
  DocumentSorter({List<DocumentKind>? kinds}) : kinds = kinds ?? documentKinds;

  final List<DocumentKind> kinds;

  /// Below this score a document is "not recognised".
  static const minimumScore = 5;

  /// [fileName] is a hint only ("AADHAR.jpeg"): it helps decide the kind,
  /// but details are read from the document's text alone.
  SortResult sort(String text, {String? fileName}) {
    text = normalizeDigits(text);
    final clues = fileName == null
        ? text
        : '$text\n${fileName.replaceAll(RegExp(r'[_\-.]+'), ' ')}';
    final scored = [
      for (final k in kinds) (k, k.score(clues)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));

    final best = scored.first;
    if (best.$2 < minimumScore) {
      return SortResult(
        kind: null,
        confidence: SortConfidence.low,
        values: const {},
        subtype: null,
        alternatives: [
          for (final s in scored.take(4))
            if (s.$2 > 0) s.$1,
        ],
      );
    }
    final second = scored.length > 1 ? scored[1].$2 : 0;
    // Clear winner with strong clues → high; close race or weak clues → lower.
    final lead = best.$2 - second;
    final confidence = best.$2 >= 10 && lead >= 4
        ? SortConfidence.high
        : best.$2 >= 7 && lead >= 2
            ? SortConfidence.medium
            : SortConfidence.low;

    return _read(best.$1, text, confidence, [
      for (final s in scored.skip(1).take(3))
        if (s.$2 > 0) s.$1,
    ]);
  }

  /// Reads [text] as [kind] (when the user corrects the sorter).
  SortResult readAs(DocumentKind kind, String text) =>
      _read(kind, normalizeDigits(text), SortConfidence.high, const []);

  SortResult _read(
    DocumentKind kind,
    String text,
    SortConfidence confidence,
    List<DocumentKind> alternatives,
  ) {
    Map<String, String> values;
    String? subtype;
    try {
      final extracted = kind.read(text);
      values = extracted.values;
      subtype = extracted.subtype;
    } catch (_) {
      // A reader must never stop the user: fall back to an empty form.
      values = const {};
    }
    return SortResult(
      kind: kind,
      confidence: confidence,
      values: values,
      subtype: subtype ?? kind.subtype,
      alternatives: alternatives,
    );
  }
}

/// "92%"-style wording for the confidence.
String confidenceLabel(SortConfidence c) => switch (c) {
      SortConfidence.high => 'Very likely',
      SortConfidence.medium => 'Probably',
      SortConfidence.low => 'Maybe',
    };

/// Keeps values short enough to show in a preview line.
String previewValue(String v) =>
    v.length <= 40 ? v : '${v.substring(0, math.min(38, v.length))}…';

// =============================================================================
// Background sorting
// =============================================================================

/// Sorts [text] on a background isolate so the screen stays smooth.
///
/// Top-level on purpose: a closure created inside a widget's method would
/// carry the widget (and its animations) along, and those can't be sent to
/// another isolate. Only the text goes over, and only plain data
/// (strings, maps, lists) comes back.
Future<SortResult> sortInBackground(String text, {String? fileName}) async {
  final message =
      await Isolate.run(() => _sortToMessage(text, fileName));
  return _fromMessage(message);
}

Map<String, Object?> _sortToMessage(String text, String? fileName) {
  final r = DocumentSorter().sort(text, fileName: fileName);
  return {
    'kind': r.kind?.id,
    'confidence': r.confidence.name,
    'values': r.values,
    'subtype': r.subtype,
    'alternatives': [for (final k in r.alternatives) k.id],
  };
}

SortResult _fromMessage(Map<String, Object?> m) {
  DocumentKind? byId(Object? id) =>
      documentKinds.where((k) => k.id == id).firstOrNull;
  return SortResult(
    kind: byId(m['kind']),
    confidence: SortConfidence.values.byName(m['confidence']! as String),
    values: Map<String, String>.from(m['values']! as Map),
    subtype: m['subtype'] as String?,
    alternatives: [
      for (final id in m['alternatives']! as List)
        if (byId(id) case final kind?) kind,
    ],
  );
}
