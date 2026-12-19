import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'app_info.dart';

/// Thin REST client for the Tijori FastAPI backend.
/// All authorization is enforced server-side; this client only presents the
/// bearer token and never asserts family/role/ownership itself.
class ApiClient {
  ApiClient({required this.baseUrl, http.Client? client})
      : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;
  String? _accessToken;

  /// Called when the server says this device was removed from the account
  /// (ADR-007); the app then signs out and deletes its keys.
  void Function()? onDeviceRemoved;

  /// Called when a web sign-in has reached its 12 hours (ADR-008).
  void Function()? onWebSessionEnded;

  /// Called when the password was reset on another device: this one is
  /// signed out (its keys stay).
  void Function()? onPasswordChanged;

  /// Called when the sign-in could not be renewed (renewal pass expired or
  /// refused): the app signs out. The device's keys stay.
  void Function()? onSessionExpired;

  /// Called when a plan's limit stops a request (402, ADR-018), with the
  /// server's explanation; the app offers an upgrade.
  void Function(String message)? onPlanLimit;

  /// Called with the new pair after a renewal, so they are saved.
  Future<void> Function(String access, String refresh)? onTokensRenewed;

  /// The renewal pass (15 minutes in the app, renewed while it's open; the
  /// web's ends with its 12 hours). Used only to get a new sign-in pass.
  String? _refreshToken;

  /// The renewal under way, shared by every request that needs it.
  Future<bool>? _renewing;

  /// Bumped on every sign-in or sign-out, so a renewal that finishes after
  /// one never brings old tokens back.
  int _session = 0;

  static const _renewPath = '/auth/token/refresh';

  /// Sets the sign-in pass. Signing out (null) also forgets the renewal pass.
  void setToken(String? token) {
    _accessToken = token;
    _session++;
    if (token == null) _refreshToken = null;
  }

  void setRefreshToken(String? token) =>
      _refreshToken = (token == null || token.isEmpty) ? null : token;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        // Recorded with consent events (ADR-015); no device id.
        'X-Tijori-Channel': appChannel,
        'X-Tijori-App-Version': appVersion,
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
      };

  Uri _uri(String path) => Uri.parse('$baseUrl/api/v1$path');

  Future<dynamic> get(String path) =>
      _send(path, () => _client.get(_uri(path), headers: _headers));

  Future<dynamic> post(String path, [Map<String, dynamic>? body]) =>
      _send(
          path,
          () => _client.post(_uri(path),
              headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> put(String path, [Map<String, dynamic>? body]) => _send(
      path,
      () => _client.put(_uri(path),
          headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> patch(String path, [Map<String, dynamic>? body]) => _send(
      path,
      () => _client.patch(_uri(path),
          headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> delete(String path) =>
      _send(path, () => _client.delete(_uri(path), headers: _headers));

  /// Uploads raw bytes (an encrypted chunk of a stream file, ADR-023).
  Future<void> putBytes(String path, List<int> data) async {
    final res = await _sendRaw(
        path,
        () => _client.put(_uri(path),
            headers: {
              ..._headers,
              'Content-Type': 'application/octet-stream',
            },
            body: data));
    _decode(res);
  }

  /// Downloads raw bytes (an encrypted chunk of a stream file, ADR-023).
  Future<Uint8List> getBytes(String path) async {
    final res =
        await _sendRaw(path, () => _client.get(_uri(path), headers: _headers));
    if (res.statusCode >= 400) _decode(res);
    return res.bodyBytes;
  }

  /// Sends a request. If the sign-in pass has expired, renews it once and
  /// sends the same request again (headers are rebuilt, so the new pass is
  /// used).
  Future<dynamic> _send(
          String path, Future<http.Response> Function() request) async =>
      _decode(await _sendRaw(path, request));

  Future<http.Response> _sendRaw(
      String path, Future<http.Response> Function() request) async {
    final sentWith = _accessToken;
    var res = await request();
    if (_passExpired(res, sentWith, path) && await _renew(sentWith)) {
      res = await request();
    }
    return res;
  }

  /// The server's answer for an expired or unreadable sign-in pass.
  bool _passExpired(http.Response res, String? sentWith, String path) {
    if (res.statusCode != 401 || sentWith == null || path == _renewPath) {
      return false;
    }
    try {
      final body = jsonDecode(res.body);
      return body is Map && body['detail'] == 'invalid token';
    } catch (_) {
      return false;
    }
  }

  /// Renews the sign-in now, while it still works, so it doesn't run out
  /// while the app is in use. Refused: [onSessionExpired], as usual.
  Future<bool> renewNow() {
    if (_accessToken == null) return Future.value(false);
    return _renewing ??= _doRenew().whenComplete(() => _renewing = null);
  }

  /// Gets a new sign-in pass. Several requests failing at once share one
  /// renewal.
  Future<bool> _renew(String? sentWith) {
    // Another request already renewed it while this one was out.
    if (_accessToken != null && _accessToken != sentWith) {
      return Future.value(true);
    }
    return _renewing ??= _doRenew().whenComplete(() => _renewing = null);
  }

  Future<bool> _doRenew() async {
    final refresh = _refreshToken;
    if (refresh == null) return false;
    final session = _session;
    final http.Response res;
    try {
      res = await _client.post(_uri(_renewPath),
          headers: {
            'Content-Type': 'application/json',
            'X-Tijori-Channel': appChannel,
            'X-Tijori-App-Version': appVersion,
          },
          body: jsonEncode({'refresh_token': refresh}));
    } catch (_) {
      // No connection: stay signed in; the original error is shown and the
      // next request tries again.
      return false;
    }
    // Signed out or in again meanwhile: this answer is for the old sign-in.
    if (session != _session) return false;
    if (res.statusCode == 200) {
      final body = jsonDecode(res.body);
      final access = body is Map ? body['access_token'] as String? ?? '' : '';
      final next = body is Map ? body['refresh_token'] as String? ?? '' : '';
      if (access.isNotEmpty) {
        _accessToken = access;
        if (next.isNotEmpty) _refreshToken = next;
        await onTokensRenewed?.call(access, _refreshToken ?? '');
        return true;
      }
    }
    // Server trouble or too many tries: stay signed in and try again later.
    if (res.statusCode != 401 && res.statusCode != 403) return false;
    // Refused. Never try this renewal pass again.
    _refreshToken = null;
    try {
      // Device removed or password changed keep their own handling.
      _decode(res);
    } on ApiException catch (e) {
      if (!_hasOwnHandling(e.message)) onSessionExpired?.call();
      return false;
    } catch (_) {
      // Not a readable answer: still refused.
    }
    onSessionExpired?.call();
    return false;
  }

  static bool _hasOwnHandling(String detail) =>
      detail.contains('removed from your account') ||
      detail.contains('web sign-in has ended') ||
      detail.contains('password was changed');

  dynamic _decode(http.Response res) {
    final body = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode >= 400) {
      final detail = body is Map ? body['detail'] : res.reasonPhrase;
      if (res.statusCode == 401 &&
          '$detail'.contains('removed from your account')) {
        onDeviceRemoved?.call();
      }
      if (res.statusCode == 401 &&
          '$detail'.contains('web sign-in has ended')) {
        onWebSessionEnded?.call();
      }
      if (res.statusCode == 401 &&
          '$detail'.contains('password was changed')) {
        onPasswordChanged?.call();
      }
      if (res.statusCode == 402) onPlanLimit?.call('$detail');
      throw ApiException(res.statusCode, detail?.toString() ?? 'error');
    }
    return body;
  }
}

class ApiException implements Exception {
  ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => 'ApiException($statusCode): $message';
}
