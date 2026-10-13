import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// Event notifications pushed by the server through Firebase ("Something
/// was shared with you", "A document is waiting in your inbox").
///
/// Pushes carry only generic text and an event `kind`; nothing private
/// passes through Google. Due-date reminders don't use this — they are
/// scheduled on the phone by ReminderService.
///
/// Push is optional: without Firebase configured (google-services.json),
/// [init] returns false and everything here is a no-op.
class PushService {
  String? _token;
  bool? _available;
  StreamSubscription<String>? _refreshSub;

  /// Event kinds the user tapped ("shared", "delivery"), so the app can
  /// open the matching screen.
  final _opened = StreamController<String>.broadcast();
  Stream<String> get opened => _opened.stream;

  /// Pushes that arrive while the app is open (Android doesn't display
  /// those itself): (title, body).
  final _foreground = StreamController<(String, String)>.broadcast();
  Stream<(String, String)> get foreground => _foreground.stream;

  bool get _platformSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Starts Firebase. False when push isn't available on this build.
  Future<bool> init() async {
    if (_available != null) return _available!;
    if (!_platformSupported) return _available = false;
    try {
      await Firebase.initializeApp();
    } catch (_) {
      // No google-services.json / GoogleService-Info.plist: push stays off.
      return _available = false;
    }
    FirebaseMessaging.onMessage.listen((m) {
      final n = m.notification;
      if (n != null) _foreground.add((n.title ?? 'Tijori', n.body ?? ''));
    });
    FirebaseMessaging.onMessageOpenedApp.listen(_handleOpen);
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null) _handleOpen(initial);
    return _available = true;
  }

  void _handleOpen(RemoteMessage m) {
    final kind = m.data['kind'];
    if (kind is String) _opened.add(kind);
  }

  /// Registers this device for the signed-in user. Best effort.
  Future<void> register(ApiClient api) async {
    if (!await init()) return;
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      if (Platform.isIOS && !await _apnsReady(messaging)) return;
      final token = await messaging.getToken();
      if (token == null) return;
      _token = token;
      await _send(api, token);
      await _refreshSub?.cancel();
      _refreshSub = FirebaseMessaging.instance.onTokenRefresh.listen((t) {
        _token = t;
        _send(api, t);
      });
    } catch (_) {
      // Push is optional; never block sign-in on it.
    }
  }

  /// On iOS, Firebase can only issue a token once Apple's push token has
  /// arrived, which can take a moment after permission is granted. False if
  /// it never comes (simulator, or push not enabled for the app).
  Future<bool> _apnsReady(FirebaseMessaging messaging) async {
    for (var i = 0; i < 10; i++) {
      if (await messaging.getAPNSToken() != null) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  Future<void> _send(ApiClient api, String token) =>
      api.post('/me/push-tokens', {
        'token': token,
        'platform': Platform.isIOS ? 'ios' : 'android',
      });

  /// On sign-out: stop this device receiving the user's pushes.
  /// Must run while still signed in (it calls the API).
  Future<void> unregister(ApiClient api) async {
    final token = _token;
    await _refreshSub?.cancel();
    _refreshSub = null;
    _token = null;
    if (token == null || _available != true) return;
    try {
      await api.post('/me/push-tokens/remove', {
        'token': token,
        'platform': Platform.isIOS ? 'ios' : 'android',
      });
    } catch (_) {
      // Server cleans up stale tokens on its own.
    }
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
  }
}
