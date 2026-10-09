import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'ocr_text.dart';

/// On-device text recognition. The image never leaves the device: no Tijori
/// server or cloud OCR service sees it.
///
/// Android and iOS use Google ML Kit; Windows uses the OCR engine built into
/// Windows (see windows/runner/text_recognition.cpp). Elsewhere (web, macOS,
/// Linux) callers fall back to manual entry.
class TextRecognitionService {
  static const _windowsChannel = MethodChannel('tijori/text_recognition');

  bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isWindows);

  /// Returns the recognised text of an image file, one printed row per line
  /// (see [joinOcrRows]).
  Future<String> recognize(String imagePath) async {
    if (!isSupported) {
      throw UnsupportedError('Text recognition needs Android, iOS or Windows');
    }
    final lines = Platform.isWindows
        ? await _recognizeOnWindows(imagePath)
        : await _recognizeWithMlKit(imagePath);
    return joinOcrRows(lines);
  }

  Future<List<OcrLine>> _recognizeOnWindows(String imagePath) async {
    final raw = await _windowsChannel.invokeListMethod<Map>(
          'recognize',
          imagePath,
        ) ??
        const [];
    return [
      for (final line in raw)
        OcrLine(
          line['text'] as String,
          left: (line['left'] as num).toDouble(),
          top: (line['top'] as num).toDouble(),
          height: (line['height'] as num).toDouble(),
        ),
    ];
  }

  Future<List<OcrLine>> _recognizeWithMlKit(String imagePath) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result =
          await recognizer.processImage(InputImage.fromFilePath(imagePath));
      return [
        for (final block in result.blocks)
          for (final line in block.lines)
            OcrLine(
              line.text,
              left: line.boundingBox.left,
              top: line.boundingBox.top,
              height: line.boundingBox.height,
            ),
      ];
    } finally {
      await recognizer.close();
    }
  }
}
