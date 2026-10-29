import 'dart:js_interop';
import 'dart:typed_data';

import 'browser_keys.dart';

/// web/tijori_keys.js, loaded by web/index.html before the app.
@JS('tijoriKeys')
external _TijoriKeys get _keys;

extension type _TijoriKeys(JSObject _) implements JSObject {
  external JSPromise<JSAny?> save(
      JSString userId, JSUint8Array rootKey, JSString deviceId);
  external JSPromise<JSUint8Array?> open(JSString userId);
  external JSPromise<JSString?> deviceId(JSString userId);
  external JSPromise<JSAny?> forget(JSString userId);
  external JSPromise<JSAny?> rememberAccount(JSString email, JSString userId);
  external JSPromise<JSString?> account(JSString email);
}

BrowserKeys platformBrowserKeys() => _WebBrowserKeys();

class _WebBrowserKeys implements BrowserKeys {
  @override
  Future<void> save(String userId, List<int> rootKey, String deviceId) =>
      _keys
          .save(userId.toJS, Uint8List.fromList(rootKey).toJS, deviceId.toJS)
          .toDart;

  @override
  Future<Uint8List?> open(String userId) async =>
      (await _keys.open(userId.toJS).toDart)?.toDart;

  @override
  Future<String?> deviceId(String userId) async =>
      (await _keys.deviceId(userId.toJS).toDart)?.toDart;

  @override
  Future<void> forget(String userId) => _keys.forget(userId.toJS).toDart;

  @override
  Future<void> rememberAccount(String email, String userId) =>
      _keys.rememberAccount(email.toJS, userId.toJS).toDart;

  @override
  Future<String?> account(String email) async =>
      (await _keys.account(email.toJS).toDart)?.toDart;
}
