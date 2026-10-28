import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Native help for the app lock (ADR-009), on channel
/// `tijori/screen_security`:
/// - `setSecure(bool)`: keep the window out of screenshots and screen
///   sharing (Android FLAG_SECURE, Windows capture exclusion). iOS can't block
///   screenshots; it reports `captured` and `screenshot` instead.
/// - from native: `screenOff` (screen off / phone or session locked),
///   `captured(bool)` (iOS recording or mirroring), `screenshot` (iOS).
class ScreenSecurity {
  ScreenSecurity._();

  static final instance = ScreenSecurity._();

  static const _channel = MethodChannel('tijori/screen_security');

  final _screenOff = StreamController<void>.broadcast();
  final _screenshot = StreamController<void>.broadcast();

  /// iOS: the screen is being recorded or mirrored.
  final captured = ValueNotifier<bool>(false);

  Stream<void> get screenOff => _screenOff.stream;
  Stream<void> get screenshotTaken => _screenshot.stream;

  var _listening = false;
  var _secureScreens = 0;

  /// Starts listening to the platform. Call once the app is running.
  void listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'screenOff':
          _screenOff.add(null);
        case 'screenshot':
          _screenshot.add(null);
        case 'captured':
          captured.value = call.arguments == true;
      }
    });
  }

  /// A sensitive screen opened; screenshots are blocked while any is open.
  void acquire() {
    if (_secureScreens++ == 0) _setSecure(true);
  }

  void release() {
    if (_secureScreens == 0) return;
    if (--_secureScreens == 0) _setSecure(false);
  }

  @visibleForTesting
  int get secureScreens => _secureScreens;

  Future<void> _setSecure(bool on) async {
    try {
      await _channel.invokeMethod<void>('setSecure', on);
    } on MissingPluginException {
      // Platforms without the native side (tests, web).
    } on PlatformException {
      // Best effort.
    }
  }
}

/// Wraps content that must not end up in a screenshot (ADR-009: backup
/// codes and revealed hidden numbers). While [enabled], screenshots are
/// blocked where the platform allows; on iOS the content is hidden during
/// screen recording, and a screenshot gets a warning.
class SecureContent extends StatefulWidget {
  const SecureContent({
    super.key,
    required this.child,
    this.enabled = true,
    this.screenshotWarning =
        "Screenshots of this aren't safe. Delete it from your photos.",
  });

  final Widget child;
  final bool enabled;
  final String screenshotWarning;

  @override
  State<SecureContent> createState() => _SecureContentState();
}

class _SecureContentState extends State<SecureContent> {
  final _security = ScreenSecurity.instance;
  StreamSubscription<void>? _shots;
  var _held = false;

  void _hold(bool on) {
    if (on == _held) return;
    _held = on;
    if (on) {
      _security.acquire();
      _shots = _security.screenshotTaken.listen((_) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(widget.screenshotWarning)));
      });
    } else {
      _security.release();
      _shots?.cancel();
      _shots = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _hold(widget.enabled);
  }

  @override
  void didUpdateWidget(SecureContent old) {
    super.didUpdateWidget(old);
    _hold(widget.enabled);
  }

  @override
  void dispose() {
    _hold(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return ValueListenableBuilder<bool>(
      valueListenable: _security.captured,
      builder: (context, recording, child) => recording
          ? const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Hidden while the screen is being recorded.'),
            )
          : child!,
      child: widget.child,
    );
  }
}
