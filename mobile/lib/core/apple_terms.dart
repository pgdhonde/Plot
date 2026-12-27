import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Apple's Standard EULA: the Terms of Use for plans bought on iPhone
/// (ADR-018 phase 5). Apple requires a working link to it in the app.
const appleTermsUrl =
    'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';

const _channel = MethodChannel('tijori/links');

/// Tests set this to see that the link was opened.
@visibleForTesting
void Function()? debugOpenAppleTerms;

/// Opens Apple's Terms of Use in Safari. The iPhone app's native side opens
/// only this one fixed address; nothing is passed to it. False if it
/// couldn't (the caller then shows the address).
Future<bool> openAppleTerms() async {
  final debug = debugOpenAppleTerms;
  if (debug != null) {
    debug();
    return true;
  }
  try {
    return await _channel.invokeMethod<bool>('openAppleTerms') ?? false;
  } catch (_) {
    return false;
  }
}
