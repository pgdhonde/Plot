import 'dart:convert';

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

  void setToken(String? token) => _accessToken = token;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        // Recorded with consent events (ADR-015); no device id.
        'X-Tijori-Channel': appChannel,
        'X-Tijori-App-Version': appVersion,
        if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
      };

  Uri _uri(String path) => Uri.parse('$baseUrl/api/v1$path');

  Future<dynamic> get(String path) async {
    final res = await _client.get(_uri(path), headers: _headers);
    return _decode(res);
  }

  Future<dynamic> post(String path, [Map<String, dynamic>? body]) async {
    final res = await _client.post(_uri(path),
        headers: _headers, body: jsonEncode(body ?? {}));
    return _decode(res);
  }

  Future<dynamic> put(String path, [Map<String, dynamic>? body]) async {
    final res = await _client.put(_uri(path),
        headers: _headers, body: jsonEncode(body ?? {}));
    return _decode(res);
  }

  Future<dynamic> patch(String path, [Map<String, dynamic>? body]) async {
    final res = await _client.patch(_uri(path),
        headers: _headers, body: jsonEncode(body ?? {}));
    return _decode(res);
  }

  Future<dynamic> delete(String path) async {
    final res = await _client.delete(_uri(path), headers: _headers);
    return _decode(res);
  }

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
