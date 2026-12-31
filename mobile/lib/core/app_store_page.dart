import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Opens Tijori's App Store page on iPhone, to update. The address is made
/// on the native side (AppDelegate.swift) from the store number alone, so
/// it never appears in the website's code (ADR-008, check_web_build.py).
const _channel = MethodChannel('tijori/links');

/// Tests set this to see which store page was opened.
@visibleForTesting
void Function(String storeId)? debugOpenAppStorePage;

/// [storeId] is digits only (from GET /app/version). False if it couldn't.
Future<bool> openAppStorePage(String storeId) async {
  if (!RegExp(r'^\d+$').hasMatch(storeId)) return false;
  final debug = debugOpenAppStorePage;
  if (debug != null) {
    debug(storeId);
    return true;
  }
  try {
    return await _channel.invokeMethod<bool>('openAppStore', {'id': storeId}) ??
        false;
  } catch (_) {
    return false;
  }
}
