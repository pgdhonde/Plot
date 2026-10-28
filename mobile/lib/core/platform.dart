import 'package:flutter/foundation.dart';

/// Where the app is running. One switch for web-only behaviour (ADR-008), so
/// tests can try the web paths without a browser.
abstract final class AppPlatform {
  /// Tests set this to pretend to be (or not be) the web.
  @visibleForTesting
  static bool? debugIsWeb;

  static bool get isWeb => debugIsWeb ?? kIsWeb;
}

/// Shown where an action is kept to the apps (ADR-008 §4).
const appOnlyMessage = 'For your safety, please do this in the Tijori app.';

/// Help text on the web (ADR-008 §4).
const webHelpMessage = 'The phone and desktop apps are the safest way to use '
    'Tijori. The website is for convenience.';
