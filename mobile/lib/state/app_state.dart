import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' hide Category;

import '../core/api_client.dart';
import '../core/crypto_service.dart';
import '../core/secure_store.dart';
import '../models/models.dart';

/// Central app controller: authentication, on-device keys, families,
/// categories and records. Keeps the device key pair in memory after unlock;
/// private key material is persisted only in the secure keystore.
class AppState extends ChangeNotifier {
  AppState({
    required this.api,
    required this.crypto,
    required this.store,
  });

  final ApiClient api;
  final CryptoService crypto;
  final SecureStore store;

  bool loading = false;
  String? error;
  bool authenticated = false;
  String? userId;

  SimpleKeyPair? _keyPair;
  SimplePublicKey? _publicKey;

  List<Category> categories = [];
  List<Family> families = [];
  Family? activeFamily;
  List<Record> records = [];

  // ---- Auth + key lifecycle (R1, R5) ----

  Future<void> registerAndSetup({
    required String email,
    required String password,
  }) async {
    await _guard(() async {
      final res = await api.post('/auth/register', {
        'email': email,
        'password': password,
      });
      await _onTokens(res as Map<String, dynamic>);
      await _ensureDeviceKey(password);
      await _afterAuth();
    });
  }

  Future<void> login({
    required String email,
    required String password,
    String? totp,
  }) async {
    await _guard(() async {
      final res = await api.post('/auth/login', {
        'email': email,
        'password': password,
        if (totp != null) 'totp': totp,
      });
      await _onTokens(res as Map<String, dynamic>);
      await _ensureDeviceKey(password);
      await _afterAuth();
    });
  }

  Future<void> _onTokens(Map<String, dynamic> res) async {
    final access = (res['access_token'] ?? '') as String;
    final refresh = (res['refresh_token'] ?? '') as String;
    api.setToken(access);
    await store.saveTokens(access, refresh);
    authenticated = access.isNotEmpty;
  }

  /// Generate the device key pair on first use; store the private key only in
  /// the secure keystore and upload only the public key + a wrapped blob.
  Future<void> _ensureDeviceKey(String passphrase) async {
    final existingPriv = await store.readPrivateKey();
    if (existingPriv != null) {
      final privBytes = base64Decode(existingPriv);
      _keyPair = await X25519().newKeyPairFromSeed(privBytes);
      _publicKey = await _keyPair!.extractPublicKey();
      return;
    }

    _keyPair = await crypto.generateKeyPair();
    _publicKey = await _keyPair!.extractPublicKey();
    final privBytes = await (_keyPair as SimpleKeyPairData).extractPrivateKeyBytes();
    await store.savePrivateKey(base64Encode(privBytes));
    await store.savePublicKey(base64Encode(_publicKey!.bytes));

    final salt = crypto.randomBytes(16);
    final kek = await crypto.deriveKek(passphrase, salt);
    final wrappedPrivate = await crypto.wrapPrivateKey(kek, privBytes);

    await api.post('/keys', {
      'public_key': base64Encode(_publicKey!.bytes),
      'version': 1,
      'kdf_salt': base64Encode(salt),
      'wrapped_private_key': wrappedPrivate,
    });
  }

  Future<void> _afterAuth() async {
    final me = await api.get('/auth/me') as Map<String, dynamic>;
    userId = me['id'] as String;
    await loadCategories();
    await loadFamilies();
  }

  Future<void> logout() async {
    api.setToken(null);
    await store.wipe();
    authenticated = false;
    userId = null;
    _keyPair = null;
    _publicKey = null;
    families = [];
    records = [];
    activeFamily = null;
    notifyListeners();
  }

  // ---- Reference data + families ----

  Future<void> loadCategories() async {
    final res = await api.get('/categories') as Map<String, dynamic>;
    categories = (res['categories'] as List)
        .map((c) => Category.fromJson(c as Map<String, dynamic>))
        .toList();
    notifyListeners();
  }

  Future<void> loadFamilies() async {
    final res = await api.get('/families') as List;
    families = res.map((f) => Family.fromJson(f as Map<String, dynamic>)).toList();
    activeFamily ??= families.isNotEmpty ? families.first : null;
    if (activeFamily != null) await loadRecords();
    notifyListeners();
  }

  Future<Family> createFamily(String name) async {
    final res = await api.post('/families', {'name_meta': name});
    final fam = Family.fromJson(res as Map<String, dynamic>);
    families = [...families, fam];
    activeFamily = fam;
    await loadRecords();
    notifyListeners();
    return fam;
  }

  void switchFamily(Family family) {
    activeFamily = family;
    loadRecords();
  }

  // ---- Records (R2, R8, R10) ----

  Future<void> loadRecords() async {
    if (activeFamily == null) return;
    final res = await api.get('/families/${activeFamily!.id}/records') as List;
    records = res.map((r) => Record.fromJson(r as Map<String, dynamic>)).toList();
    notifyListeners();
  }

  List<Category> get pillars => categories;

  List<Record> recordsForCategory(String categoryId) =>
      records.where((r) => r.category == categoryId).toList();

  /// Create a record, encrypting each sensitive field on-device first.
  Future<Record> createRecord({
    required String categoryId,
    required String subtype,
    required String title,
    required Map<String, String> fieldValues,
  }) async {
    if (activeFamily == null) {
      throw StateError('No active family');
    }
    final encFields = <Map<String, dynamic>>[];
    for (final entry in fieldValues.entries) {
      if (entry.value.trim().isEmpty) continue;
      final ef = await crypto.encryptField(
        fieldKey: entry.key,
        plaintext: entry.value,
        recipientPublicKey: _publicKey!,
        senderKeyPair: _keyPair!,
      );
      encFields.add(ef.toJson());
    }
    final res = await api.post('/records', {
      'family_id': activeFamily!.id,
      'category': categoryId,
      'subtype_meta': subtype,
      'title_meta': title,
      'fields': encFields,
    });
    final rec = Record.fromJson(res as Map<String, dynamic>);
    records = [...records, rec];
    notifyListeners();
    return rec;
  }

  /// Decrypt all readable fields of a record for display (device-only).
  Future<Map<String, String>> decryptRecord(Record record) async {
    final out = <String, String>{};
    for (final f in record.fields) {
      if (f.wrappedDek.isEmpty) continue;
      try {
        final value = await crypto.decryptField(
          field: f,
          recipientKeyPair: _keyPair!,
          senderPublicKey: _publicKey!,
        );
        out[f.fieldKey] = value;
      } catch (_) {
        out[f.fieldKey] = '•••• (unable to decrypt)';
      }
    }
    return out;
  }

  // ---- helpers ----

  Future<void> _guard(Future<void> Function() action) async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on ApiException catch (e) {
      error = e.message;
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }
}
