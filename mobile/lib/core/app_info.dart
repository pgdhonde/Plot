import 'package:flutter/foundation.dart';

/// This build's version, as in pubspec.yaml (a test keeps them equal).
/// Sent with each request so consent events record which build was used
/// (ADR-015).
const appVersion = '0.1.0+20';

/// Where the app runs: android, ios, web, windows, macos or linux.
String get appChannel {
  if (kIsWeb) return 'web';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.iOS => 'ios',
    TargetPlatform.windows => 'windows',
    TargetPlatform.macOS => 'macos',
    TargetPlatform.linux => 'linux',
    _ => 'unknown',
  };
}
