import 'dart:async';

import 'dart:convert';



import 'package:cryptography/cryptography.dart';

import 'package:flutter/foundation.dart'

    hide Category;



import '../core/api_client.dart';

import '../core/crypto_service.dart';

import '../core/secure_store.dart';

import '../models/models.dart';

import '../models/record_link_models.dart';

import '../core/family_plan.dart';

import '../core/readiness.dart';

import '../core/push_service.dart';

import '../core/reminder_service.dart';

import '../models/activity_models.dart';

import '../models/attachment_models.dart';

import '../models/contact_models.dart';

import '../models/flow_models.dart';

import '../models/inbox_models.dart';

import '../models/share_models.dart';

import '../models/signup_models.dart';



/// Central application controller.

///

/// V2 security model:

///

/// - login password is authentication only

/// - random User Root Key protects account encryption identity

/// - account X25519 key encrypts/shares records

/// - each trusted device gets its own X25519 identity

/// - independent Recovery Key protects the URK

class AppState extends ChangeNotifier {

  AppState({

    required this.api,

    required this.crypto,

    required this.store,

  });



  final ApiClient api;

  final CryptoService crypto;

  final SecureStore store;

  /// Phone reminders for Activity items (scheduled on this device).
  final ReminderService reminders = ReminderService();

  /// Server-pushed event notifications (shares, inbox deliveries).
  final PushService push = PushService();



  bool loading = false;

  String? error;



  bool authenticated = false;

  String? userId;



  /// True when login succeeds but this device does not possess the encryption

  /// identity needed to decrypt existing content.

  bool cryptoRecoveryRequired = false;



  /// Shown ONLY immediately after first crypto setup.

  ///

  /// The application should display this to the user and require them to save

  /// it securely.

  ///

  /// It is intentionally not persisted to the backend.

  String? recoveryKeyForBackup;



  // ---------------------------------------------------------------------------

  // Encryption identity held in memory

  // ---------------------------------------------------------------------------



SimpleKeyPair? _accountKeyPair;

SimplePublicKey? _accountPublicKey;// ignore: unused_field
SimpleKeyPair? _deviceKeyPair;// ignore: unused_field
SimplePublicKey? _devicePublicKey;// ignore: unused_field
SecretKey? _userRootKey;// ignore: unused_field

  // ---------------------------------------------------------------------------

  // App data

  // ---------------------------------------------------------------------------



  List<Category> categories = [];

  List<Family> families = [];

  /// Records in the active family that other members shared with me.
  List<Record> sharedInFamily = [];

  /// Setup answers and checklist progress for the active family. Kept on
  /// this device only (encrypted storage), never sent to the server.
  FamilyPlan plan = FamilyPlan();



  Family? activeFamily;



  List<Record> records = [];

  /// All links between this family's records (drives readiness scoring).
  List<RecordLinkModel> familyLinks = [];

  /// Tasks, reminders, alerts and risks across the active family.
  List<ActivityItem> activities = [];

  /// Guided plans started across the active family.
  List<FlowRunItem> flowRuns = [];

  /// Family members and trusted contacts records can be shared with.
  List<ContactItem> contacts = [];

  final Map<String, List<FlowBlueprint>> _blueprints = {};



  // ---------------------------------------------------------------------------

  // Authentication

  // ---------------------------------------------------------------------------



  // ---------------------------------------------------------------------------
  // Verified signup (email code + SMS code)
  // ---------------------------------------------------------------------------

  /// Starts signup: the server sends a code to the email and to the mobile.
  /// Throws [ApiException] (e.g. 409 already registered, 429 too many tries).
  Future<SignupSession> startSignup({
    required String displayName,
    required String email,
    required String mobile,
    required String password,
  }) async {
    final res = await api.post('/auth/signup/start', {
      'display_name': displayName,
      'email': email,
      'mobile': mobile,
      'password': password,
    }) as Map<String, dynamic>;
    return SignupSession(
      id: res['signup_id'] as String,
      email: res['email'] as String,
      mobile: res['mobile'] as String,
      emailVerified: res['email_verified'] as bool,
      mobileVerified: res['mobile_verified'] as bool,
    );
  }

  /// [channel] is 'email' or 'mobile'.
  Future<SignupSession> verifySignupCode(
    SignupSession session,
    String channel,
    String code,
  ) async {
    final res = await api.post('/auth/signup/verify-$channel', {
      'signup_id': session.id,
      'otp': code,
    }) as Map<String, dynamic>;
    return session.copyWith(
      emailVerified: res['email_verified'] as bool,
      mobileVerified: res['mobile_verified'] as bool,
    );
  }

  /// Returns how many seconds until another code can be requested.
  Future<int> resendSignupCode(SignupSession session, String channel) async {
    final res = await api.post('/auth/signup/resend', {
      'signup_id': session.id,
      'channel': channel,
    }) as Map<String, dynamic>;
    return res['resend_after_seconds'] as int;
  }

  /// Creates the account once both codes are verified, then sets up this
  /// device's encryption keys exactly like a normal registration.
  Future<void> completeSignup(SignupSession session) async {
    await _guard(() async {
      final res = await api.post('/auth/signup/complete', {
        'signup_id': session.id,
      });
      await _onTokens(res as Map<String, dynamic>);
      await _bindDeviceStorageToUser();
      await _setupCryptoIdentity();
      await _afterAuth();
      unawaited(push.register(api));
    });
  }

  Future<void> registerAndSetup({

    required String email,

    required String password,

    String displayName = '',

  }) async {

    await _guard(() async {

      final res =

          await api.post(

        '/auth/register',

        {

          'email': email,

          'password': password,

          'display_name': displayName,

        },

      );



      await _onTokens(

        res as Map<String, dynamic>,

      );



      // Critical:

      //

      // PASSWORD IS NOT PASSED INTO CRYPTO SETUP.

      await _bindDeviceStorageToUser();

      await _setupCryptoIdentity();



      await _afterAuth();
      unawaited(push.register(api));

    });

  }



  Future<void> login({

    required String email,

    required String password,

    String? totp,

  }) async {

    await _guard(() async {

      final res =

          await api.post(

        '/auth/login',

        {

          'email': email,

          'password': password,

          if (totp != null)

            'totp': totp,

        },

      );



      final map =

          res as Map<String, dynamic>;



      if (map['mfa_required'] == true) {

        throw StateError(

          'MFA code required',

        );

      }



      await _onTokens(map);



      /// Restore encryption identity ONLY from trusted-device local storage.

      ///

      /// If it does not exist, DO NOT create another account key.

      ///

      /// Creating another key would make previously encrypted data unreadable.

      final serverPublicKey = await _bindDeviceStorageToUser();

      final restored = await _restoreLocalCryptoIdentity(

        expectedPublicKey: serverPublicKey,

      );



      cryptoRecoveryRequired =

          !restored;



      await _afterAuth();
      unawaited(push.register(api));

    });

  }



  Future<void> _onTokens(

    Map<String, dynamic> res,

  ) async {

    final access =

        (res['access_token'] ?? '')

            as String;



    final refresh =

        (res['refresh_token'] ?? '')

            as String;



    if (access.isEmpty) {

      authenticated = false;

      return;

    }



    api.setToken(access);



    await store.saveTokens(

      access,

      refresh,

    );



    authenticated = true;

  }



  // ---------------------------------------------------------------------------

  // First-device crypto setup

  // ---------------------------------------------------------------------------



  Future<void> _setupCryptoIdentity() async {

    // -----------------------------------------------------------------------

    // 1. Generate random User Root Key

    // -----------------------------------------------------------------------



    final urk =

        await crypto.generateUserRootKey();



    final urkBytes =

        await urk.extractBytes();



    // -----------------------------------------------------------------------

    // 2. Generate long-term account X25519 identity

    // -----------------------------------------------------------------------



    final accountKeyPair =

        await crypto.generateKeyPair();



    final accountPublicKey =

        await accountKeyPair

            .extractPublicKey();



    final accountPrivateBytes =

        await accountKeyPair

            .extractPrivateKeyBytes();



    // -----------------------------------------------------------------------

    // 3. Encrypt account private key using URK

    // -----------------------------------------------------------------------



    final encryptedAccountPrivate =

        await crypto.encryptSecret(

      wrappingKey: urk,

      plaintext:

          accountPrivateBytes,

    );



    // -----------------------------------------------------------------------

    // 4. Generate this device's independent X25519 key

    // -----------------------------------------------------------------------



    final deviceKeyPair =

        await crypto.generateKeyPair();



    final devicePublicKey =

        await deviceKeyPair

            .extractPublicKey();



    final devicePrivateBytes =

        await deviceKeyPair

            .extractPrivateKeyBytes();



    // -----------------------------------------------------------------------

    // 5. Wrap URK for this device

    // -----------------------------------------------------------------------



    final deviceWrappedUrk =

        await crypto

            .wrapSecretForRecipient(

      secretBytes: urkBytes,

      recipientPublicKey:

          devicePublicKey,

    );



    // -----------------------------------------------------------------------

    // 6. Generate independent Recovery Key

    // -----------------------------------------------------------------------



    final recoveryKey =

        await crypto.generateRecoveryKey();



    // Recovery Key encrypts URK.

    final recoveryWrappedUrk =

        await crypto.encryptSecret(

      wrappingKey: recoveryKey,

      plaintext: urkBytes,

    );



    // Printable recovery secret shown once to the user.

    final recoveryCode =

        await crypto

            .recoveryKeyToString(

      recoveryKey,

    );



    // -----------------------------------------------------------------------

    // 7. Send ONLY encrypted/public material to backend

    // -----------------------------------------------------------------------



    final response =

        await api.post(

      '/crypto/setup',

      {

        'account_public_key':

            base64Encode(

          accountPublicKey.bytes,

        ),



        'encrypted_account_private_key':

            encryptedAccountPrivate

                .ciphertext,



        'private_key_nonce':

            encryptedAccountPrivate

                .nonce,



        'device_name':

            _deviceName(),



        'device_public_key':

            base64Encode(

          devicePublicKey.bytes,

        ),



        'device_wrapped_urk':

            deviceWrappedUrk

                .ciphertext,



        'device_wrapped_urk_nonce':

            deviceWrappedUrk.nonce,



        'recovery_wrapped_urk':

            recoveryWrappedUrk

                .ciphertext,



        'recovery_nonce':

            recoveryWrappedUrk.nonce,



        'crypto_version': 2,

      },

    );



    final responseMap =

        response as Map<String, dynamic>;



    final deviceId =

        responseMap['device_id']

            as String;



    // -----------------------------------------------------------------------

    // 8. Persist trusted-device material locally

    // -----------------------------------------------------------------------



    await store.saveCryptoVersion(2);



    await store.saveUserRootKey(

      base64Encode(urkBytes),

    );



    await store.saveAccountPublicKey(

      base64Encode(

        accountPublicKey.bytes,

      ),

    );



    await store

        .saveAccountEncryptedPrivateKey(

      encryptedAccountPrivate

          .ciphertext,

    );



    await store

        .saveAccountPrivateKeyNonce(

      encryptedAccountPrivate.nonce,

    );



    await store.saveDeviceId(

      deviceId,

    );



    await store.saveDevicePrivateKey(

      base64Encode(

        devicePrivateBytes,

      ),

    );



    await store.saveDevicePublicKey(

      base64Encode(

        devicePublicKey.bytes,

      ),

    );



    // -----------------------------------------------------------------------

    // 9. Keep active identity in memory

    // -----------------------------------------------------------------------



    _userRootKey = urk;



    _accountKeyPair =

        accountKeyPair;



    _accountPublicKey =

        accountPublicKey;



    _deviceKeyPair =

        deviceKeyPair;



    _devicePublicKey =

        devicePublicKey;



    cryptoRecoveryRequired =

        false;



    // The UI should display this ONCE and make the user save it.

    recoveryKeyForBackup =

        recoveryCode;

  }



  // ---------------------------------------------------------------------------

  // Restore crypto on same trusted device

  // ---------------------------------------------------------------------------



  /// Which account this device's stored keys belong to, and that account's
  /// public key on the server (null if it has none yet).
  ///
  /// Keys saved before per-account storage are moved under this account only
  /// if they match its server key — otherwise they belong to someone else
  /// who used this device and are left alone.
  Future<String?> _bindDeviceStorageToUser() async {
    final me = await api.get('/auth/me') as Map<String, dynamic>;
    userId = me['id'] as String;
    store.scopeToUser(userId);

    String? serverKey;
    try {
      final profile = await api.get('/crypto/profile') as Map<String, dynamic>;
      serverKey = profile['account_public_key'] as String?;
    } on ApiException {
      serverKey = null; // no encryption identity set up yet
    }

    final unscoped = await store.readUnscopedAccountPublicKey();
    if (unscoped != null && serverKey != null && unscoped == serverKey) {
      await store.adoptUnscopedIdentity();
    }
    return serverKey;
  }

  Future<bool> _restoreLocalCryptoIdentity({String? expectedPublicKey}) async {

    final urkB64 =

        await store

            .readUserRootKey();



    final encryptedPrivate =

        await store

            .readAccountEncryptedPrivateKey();



    final privateNonce =

        await store

            .readAccountPrivateKeyNonce();



    final accountPublicB64 =

        await store

            .readAccountPublicKey();



    if (urkB64 == null ||

        encryptedPrivate == null ||

        privateNonce == null ||

        accountPublicB64 == null) {

      return false;

    }



    try {

      final urk =

          SecretKey(

        base64Decode(urkB64),

      );



      final accountPrivateBytes =

          await crypto.decryptSecret(

        wrappingKey: urk,

        ciphertext:

            encryptedPrivate,

        nonce:

            privateNonce,

      );



      final keyPair =

          await X25519()

              .newKeyPairFromSeed(

        accountPrivateBytes,

      );



      final calculatedPublic =

          await keyPair

              .extractPublicKey();



      final expectedPublic =

          base64Decode(

        accountPublicB64,

      );



      if (!listEquals(
        calculatedPublic.bytes,
        expectedPublic,
      )) {
        throw StateError(
          'Account encryption key validation failed',
        );
      }

      // The keys must be this account's keys, not another user's.
      if (expectedPublicKey != null &&
          !listEquals(calculatedPublic.bytes, base64Decode(expectedPublicKey))) {
        throw StateError('Stored keys belong to a different account');
      }



      _userRootKey =

          urk;



      _accountKeyPair =

          keyPair;



      _accountPublicKey =

          calculatedPublic;



      // Restore device key if available.

      final devicePrivateB64 =

          await store

              .readDevicePrivateKey();



      final devicePublicB64 =

          await store

              .readDevicePublicKey();



      if (devicePrivateB64 != null &&

          devicePublicB64 != null) {

        final deviceKeyPair =

            await X25519()

                .newKeyPairFromSeed(

          base64Decode(

            devicePrivateB64,

          ),

        );



        final calculatedDevicePublic =

            await deviceKeyPair

                .extractPublicKey();



        if (listEquals(

          calculatedDevicePublic.bytes,

          base64Decode(

            devicePublicB64,

          ),

        )) {

          _deviceKeyPair =

              deviceKeyPair;



          _devicePublicKey =

              calculatedDevicePublic;

        }

      }



      return true;

    } catch (_) {

      _userRootKey = null;

      _accountKeyPair = null;

      _accountPublicKey = null;



      return false;

    }

  }



  /// Called after the UI has confirmed that the user saved the Recovery Key.

  ///

  /// This removes it from application memory.

  void acknowledgeRecoveryKeySaved() {

    recoveryKeyForBackup = null;

    notifyListeners();

  }



  // ---------------------------------------------------------------------------

  // Authenticated application bootstrap

  // ---------------------------------------------------------------------------



  Future<void> _afterAuth() async {

    final me =

        await api.get(

      '/auth/me',

    ) as Map<String, dynamic>;



    userId =

        me['id'] as String;



    await loadCategories();

    await loadFamilies();

  }



  // ---------------------------------------------------------------------------

  // Logout

  // ---------------------------------------------------------------------------



  Future<void> logout() async {
    // Reminders show decrypted titles: never leave them for the next user.
    await reminders.cancelAll().catchError((_) {});

    // While still signed in: stop this device getting this user's pushes.
    await push.unregister(api);

    api.setToken(null);



    // IMPORTANT:

    //

    // Do NOT wipe encryption keys during ordinary logout.

    await store.clearSession();



    authenticated = false;

    userId = null;



    categories = [];

    families = [];

    records = [];
    sharedInFamily = [];
    plan = FamilyPlan();

    activeFamily = null;



    // Clear in-memory sensitive cryptographic material.

    _userRootKey = null;

    _accountKeyPair = null;

    _accountPublicKey = null;

    _deviceKeyPair = null;

    _devicePublicKey = null;



    recoveryKeyForBackup = null;
    cryptoRecoveryRequired = false;
    store.scopeToUser(null);
    notifyListeners();

  }



  /// Explicitly remove this trusted device.

  ///

  /// Later this should first revoke the device on the backend, then wipe local

  /// cryptographic material.

  Future<void> wipeThisDevice() async {

    api.setToken(null);



    await store.wipeAll();



    authenticated = false;

    userId = null;



    _userRootKey = null;

    _accountKeyPair = null;

    _accountPublicKey = null;

    _deviceKeyPair = null;

    _devicePublicKey = null;



    categories = [];

    families = [];

    records = [];
    sharedInFamily = [];
    plan = FamilyPlan();

    activeFamily = null;



    recoveryKeyForBackup = null;

    cryptoRecoveryRequired = true;



    notifyListeners();

  }



  // ---------------------------------------------------------------------------

  // Families / reference data

  // ---------------------------------------------------------------------------



  Future<void> loadCategories() async {

    final res =

        await api.get(

      '/categories',

    ) as Map<String, dynamic>;



    categories =

        (res['categories'] as List)

            .map(

              (c) =>

                  Category.fromJson(

                c as Map<

                    String,

                    dynamic>,

              ),

            )

            .toList();



    notifyListeners();

  }



  Future<void> loadFamilies() async {

    final res =

        await api.get(

      '/families',

    ) as List;



    families =

        res

            .map(

              (f) =>

                  Family.fromJson(

                f as Map<

                    String,

                    dynamic>,

              ),

            )

            .toList();



    activeFamily ??=

        families.isNotEmpty

            ? families.first

            : null;



    if (activeFamily != null) {

      await loadRecords();

    }



    notifyListeners();

  }



  Future<Family> createFamily(

    String name,

  ) async {

    final res =

        await api.post(

      '/families',

      {

        'name_meta': name,

      },

    );



    final family =

        Family.fromJson(

      res as Map<String, dynamic>,

    );



    families = [

      ...families,

      family,

    ];



    activeFamily = family;



    await loadRecords();



    notifyListeners();



    return family;

  }



  /// Shows [family]'s records (and what its members shared with me).
  Future<void> switchFamily(Family family) async {
    activeFamily = family;
    records = [];
    sharedInFamily = [];
    plan = FamilyPlan();
    notifyListeners();
    await loadRecords();
  }



  // ---------------------------------------------------------------------------

  // Records

  // ---------------------------------------------------------------------------



  Future<void> loadRecords() async {

    if (activeFamily == null) {

      return;

    }



    final res =

        await api.get(

      '/families/'

      '${activeFamily!.id}'

      '/records',

    ) as List;



    final all = [
      for (final r in res) Record.fromJson(r as Map<String, dynamic>),
    ];
    // My own records drive readiness, tasks and plans; records family
    // members shared with me are listed separately.
    records = [for (final r in all) if (r.ownerUserId == userId) r];
    sharedInFamily = [for (final r in all) if (r.ownerUserId != userId) r];
    try {
      plan = FamilyPlan.decode(await store.readFamilyPlan(activeFamily!.id));
    } catch (_) {
      plan = FamilyPlan();
    }



    await loadFamilyLinks(notify: false);

    await loadActivities(notify: false);

    await loadFlows(notify: false);

    await loadContacts(notify: false);

    notifyListeners();

  }



  List<Category> get pillars =>

      categories;



  /// Display name for a category id, falling back to the id itself.
  String categoryName(String categoryId) {
    for (final category in categories) {
      if (category.id == categoryId) return category.name;
    }
    return categoryId;
  }

  /// Records in [categoryId] that family members shared with me.
  List<Record> sharedForCategory(String categoryId) =>
      [for (final r in sharedInFamily) if (r.category == categoryId) r];

  List<Record> recordsForCategory(

    String categoryId,

  ) {

    return records

        .where(

          (r) =>

              r.category ==

              categoryId,

        )

        .toList();

  }



  /// Create and encrypt a record.

  Future<Record> createRecord({

    required String categoryId,

    required String subtype,

    required String title,

    required Map<String, String>

        fieldValues,

  }) async {

    if (activeFamily == null) {

      throw StateError(

        'No active family',

      );

    }



    if (_accountKeyPair == null ||

        _accountPublicKey == null) {

      throw StateError(

        'Encryption identity unavailable. '

        'Recover this device before creating records.',

      );

    }



    final encryptedFields =

        <Map<String, dynamic>>[];



    for (final entry

        in fieldValues.entries) {

      if (entry.value.trim().isEmpty) {

        continue;

      }



      final encrypted =

          await crypto.encryptField(

        fieldKey: entry.key,

        plaintext: entry.value,

        recipientPublicKey:

            _accountPublicKey!,

        senderKeyPair:

            _accountKeyPair!,

      );



      encryptedFields.add(

        encrypted.toJson(),

      );

    }



    final res =

        await api.post(

      '/records',

      {

        'family_id':

            activeFamily!.id,

        'category':

            categoryId,

        'subtype_meta':

            subtype,

        'title_meta':

            title,

        'fields':

            encryptedFields,

      },

    );



    final record =

        Record.fromJson(

      res as Map<String, dynamic>,

    );



    records = [

      ...records,

      record,

    ];



    notifyListeners();



    return record;

  }



  /// Decrypt readable record fields locally.
  Future<Map<String, String>> decryptRecord(Record record) =>
      decryptFields(record.fields);

  /// Decrypt fields sealed to this account (record fields or inbox items).

  Future<Map<String, String>>

      decryptFields(

    List<EncryptedField> fields,

  ) async {

    if (_accountKeyPair == null ||

        _accountPublicKey == null) {

      throw StateError(

        'Encryption identity unavailable. '

        'Recovery is required.',

      );

    }



    final output =

        <String, String>{};



    for (final field

        in fields) {

      if (field.wrappedDek.isEmpty) {

        continue;

      }



      try {

        final value =

            await crypto.decryptField(

          field: field,

          recipientKeyPair:

              _accountKeyPair!,

          senderPublicKey:

              _accountPublicKey!,

        );



        output[field.fieldKey] =

            value;

      } catch (_) {

        output[field.fieldKey] =

            '•••• (unable to decrypt)';

      }

    }



    return output;

  }




  // ---------------------------------------------------------------------------
  // Cross-category record links
  // ---------------------------------------------------------------------------

  Future<List<RecordLinkModel>> loadRecordLinks(
    String recordId,
  ) async {
    final response = await api.get(
      '/records/$recordId/links',
    );

    final list = response as List;

    return list
        .map(
          (item) => RecordLinkModel.fromJson(
            item as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  Future<List<LinkCandidate>> loadLinkCandidates(
    String recordId,
  ) async {
    final response = await api.get(
      '/records/$recordId/link-candidates',
    );

    final list = response as List;

    return list
        .map(
          (item) => LinkCandidate.fromJson(
            item as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  Future<RecordLinkModel> createRecordLink({
    required String recordId,
    required String targetRecordId,
    required String relationship,
  }) async {
    final response = await api.post(
      '/records/$recordId/links',
      {
        'to_record': targetRecordId,
        'relationship': relationship,
      },
    );

    final link = RecordLinkModel.fromJson(
      response as Map<String, dynamic>,
    );
    familyLinks = [...familyLinks, link];
    notifyListeners();
    return link;
  }

  Future<void> deleteRecordLink({
    required String recordId,
    required String linkId,
  }) async {
    await api.delete(
      '/records/$recordId/links/$linkId',
    );
    familyLinks = familyLinks.where((l) => l.id != linkId).toList();
    notifyListeners();
  }

  /// Links between all of the active family's records, in one call.
  Future<void> loadFamilyLinks({bool notify = true}) async {
    if (activeFamily == null) return;
    try {
      final response =
          await api.get('/families/${activeFamily!.id}/links') as List;
      familyLinks = response
          .map((l) => RecordLinkModel.fromJson(l as Map<String, dynamic>))
          .toList();
    } on ApiException {
      // Older backend without the endpoint: score on fields only.
      familyLinks = [];
    }
    if (notify) notifyListeners();
  }

  /// Readiness of the active family's records, computed on this device.
  ReadinessEngine get readiness => ReadinessEngine(
        categories: categories,
        records: records,
        links: familyLinks,
      );

  // ---------------------------------------------------------------------------
  // Attachments + field updates
  // ---------------------------------------------------------------------------

  (SimpleKeyPair, SimplePublicKey) _identity() {
    if (_accountKeyPair == null || _accountPublicKey == null) {
      throw StateError(
        'Encryption identity unavailable. Recover this device first.',
      );
    }
    return (_accountKeyPair!, _accountPublicKey!);
  }

  /// Encrypts [bytes] and its file name on this device, then uploads both.
  Future<AttachmentItem> uploadAttachment({
    required String recordId,
    required List<int> bytes,
    required String fileName,
    required String mimeType,
    String kind = 'document',
  }) async {
    if (bytes.length > attachmentMaxBytes) {
      throw StateError('Files must be 10 MB or smaller');
    }
    final (keyPair, publicKey) = _identity();
    final name = await crypto.encryptBytes(
      data: utf8.encode(fileName),
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    final content = await crypto.encryptBytes(
      data: bytes,
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    final res = await api.post('/records/$recordId/attachments', {
      'kind': kind,
      'mime_type': mimeType,
      'size_bytes': bytes.length,
      'name': name.toJson(),
      'content': content.toJson(),
    });
    return _attachmentFromJson(res as Map<String, dynamic>, keyPair);
  }

  Future<AttachmentItem> _attachmentFromJson(
    Map<String, dynamic> json,
    SimpleKeyPair keyPair,
  ) async {
    String name;
    try {
      name = utf8.decode(await crypto.decryptBytes(
        sealed: SealedBytes.fromJson(json['name'] as Map<String, dynamic>),
        recipientKeyPair: keyPair,
      ));
    } catch (_) {
      name = 'Encrypted file';
    }
    return AttachmentItem(
      id: json['id'] as String,
      recordId: json['record_id'] as String,
      name: name,
      kind: json['kind'] as String,
      mimeType: json['mime_type'] as String,
      sizeBytes: json['size_bytes'] as int,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }

  Future<List<AttachmentItem>> loadAttachments(String recordId) async {
    final (keyPair, _) = _identity();
    final res = await api.get('/records/$recordId/attachments') as List;
    return [
      for (final item in res)
        await _attachmentFromJson(item as Map<String, dynamic>, keyPair),
    ];
  }

  /// Downloads and decrypts an attachment's content on this device.
  Future<Uint8List> downloadAttachment(String attachmentId) async {
    final (keyPair, _) = _identity();
    final res = await api.get('/attachments/$attachmentId/content')
        as Map<String, dynamic>;
    return crypto.decryptBytes(
      sealed: SealedBytes.fromJson(res['content'] as Map<String, dynamic>),
      recipientKeyPair: keyPair,
    );
  }

  Future<void> deleteAttachment(String attachmentId) async {
    await api.delete('/attachments/$attachmentId');
  }

  /// Adds or replaces fields on an existing record (values encrypted here).
  Future<Record> updateRecordFields(
    String recordId,
    Map<String, String> values,
  ) async {
    final (keyPair, publicKey) = _identity();
    final fields = [
      for (final e in values.entries)
        if (e.value.trim().isNotEmpty)
          (await crypto.encryptField(
            fieldKey: e.key,
            plaintext: e.value.trim(),
            recipientPublicKey: publicKey,
            senderKeyPair: keyPair,
          ))
              .toJson(),
    ];
    final res = await api.post('/records/$recordId/fields', {'fields': fields});
    final updated = Record.fromJson(res as Map<String, dynamic>);
    records = [
      for (final r in records) r.id == recordId ? updated : r,
    ];
    notifyListeners();
    return updated;
  }

  /// Saves an edit to [record]. Changed values are encrypted here with fresh
  /// keys, cleared values are deleted, and the name/type are updated when
  /// given. People the record is shared with keep seeing the details they
  /// were given: their keys for the new values are re-wrapped on this device.
  Future<RecordEditResult> editRecord({
    required Record record,
    required Map<String, String> changed,
    String? title,
    String? subtype,
  }) async {
    var updated = record;
    if (title != null || subtype != null) {
      final res = await api.patch('/records/${record.id}', {
        if (title != null) 'title_meta': title,
        if (subtype != null) 'subtype_meta': subtype,
      });
      updated = Record.fromJson(res as Map<String, dynamic>);
    }

    final values = {
      for (final e in changed.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    };
    final removed = [
      for (final e in changed.entries)
        if (e.value.trim().isEmpty) e.key,
    ];
    if (values.isNotEmpty || removed.isNotEmpty) {
      final (keyPair, publicKey) = _identity();
      final fields = [
        for (final e in values.entries)
          (await crypto.encryptField(
            fieldKey: e.key,
            plaintext: e.value,
            recipientPublicKey: publicKey,
            senderKeyPair: keyPair,
          ))
              .toJson(),
      ];
      final res = await api.post('/records/${record.id}/fields', {
        'fields': fields,
        'remove_field_keys': removed,
      });
      updated = Record.fromJson(res as Map<String, dynamic>);
    }
    records = [for (final r in records) r.id == record.id ? updated : r];
    notifyListeners();

    if (values.isEmpty) return RecordEditResult(record: updated);
    var sharedWith = 0;
    var failures = 0;
    final present = {for (final f in updated.fields) f.fieldKey};
    for (final grant in await loadRecordShares(record.id)) {
      if (!grant.fields.any(values.containsKey)) continue;
      final scope = grant.fields.where(present.contains).toList();
      try {
        await shareRecord(
          record: updated,
          email: grant.email,
          fieldKeys: scope,
          expiresAt: grant.expiresAt,
        );
        sharedWith++;
      } catch (e) {
        debugPrint('Re-sharing edited details failed: $e');
        failures++;
      }
    }
    return RecordEditResult(
      record: updated,
      sharedWith: sharedWith,
      shareFailures: failures,
    );
  }

  /// Saves the setup answers / progress for the active family.
  Future<void> savePlan(FamilyPlan updated) async {
    plan = updated;
    notifyListeners();
    final family = activeFamily;
    if (family == null) return;
    try {
      await store.saveFamilyPlan(family.id, updated.encode());
    } catch (e) {
      debugPrint('Saving the family plan failed: $e');
    }
  }

  /// A plan item was added (or the user said it doesn't apply).
  Future<void> markPlanItem(String itemId, {bool skipped = false}) async {
    if (skipped) {
      plan.skipped.add(itemId);
    } else {
      plan.completed.add(itemId);
    }
    await savePlan(plan);
  }

  /// The active family's records connected to [recordId].
  List<Record> connectedRecords(String recordId) {
    final ids = {
      for (final l in familyLinks)
        if (l.fromRecord == recordId || l.toRecord == recordId)
          l.otherRecordId(recordId),
    };
    return [for (final r in records) if (ids.contains(r.id)) r];
  }

  // ---------------------------------------------------------------------------
  // Activities (tasks, reminders, alerts, risks)
  // ---------------------------------------------------------------------------

  Future<ActivityItem> _activityFromJson(Map<String, dynamic> json) async {
    var title = 'Encrypted item';
    var notes = '';
    String? remindAt;
    DateTime? remindOn;
    var alarm = false;
    var readable = false;
    final content = json['content'];
    if (content is Map<String, dynamic> && _accountKeyPair != null) {
      try {
        final clear = await crypto.decryptBytes(
          sealed: SealedBytes.fromJson(content),
          recipientKeyPair: _accountKeyPair!,
        );
        final payload = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
        title = (payload['title'] ?? '') as String;
        notes = (payload['notes'] ?? '') as String;
        remindAt = payload['remind_at'] as String?;
        remindOn = DateTime.tryParse((payload['remind_on'] ?? '') as String);
        alarm = payload['alarm'] == true;
        readable = true;
      } catch (_) {
        // Leave as "Encrypted item".
      }
    }
    final due = json['due'] as String?;
    return ActivityItem(
      id: json['id'] as String,
      recordId: json['record_id'] as String,
      kind: json['kind'] as String,
      priority: json['priority'] as String,
      due: due == null ? null : DateTime.parse(due),
      status: json['status'] as String,
      title: title,
      notes: notes,
      readable: readable,
      remindAt: remindAt,
      remindOn: remindOn,
      alarm: alarm,
    );
  }

  Future<Map<String, dynamic>> _sealActivity(
    String title,
    String notes, [
    String? remindAt,
    DateTime? remindOn,
    bool alarm = false,
  ]) async {
    final (keyPair, publicKey) = _identity();
    final sealed = await crypto.encryptBytes(
      data: utf8.encode(jsonEncode({
        'title': title,
        'notes': notes,
        if (remindAt != null) 'remind_at': remindAt,
        if (remindOn != null)
          'remind_on': '${_isoDate(remindOn)}T'
              '${formatHourMinute(remindOn.hour, remindOn.minute)}',
        if (alarm && remindOn != null) 'alarm': true,
      })),
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    return sealed.toJson();
  }

  String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> loadActivities({bool notify = true}) async {
    if (activeFamily == null) return;
    try {
      final res =
          await api.get('/families/${activeFamily!.id}/activities') as List;
      activities = [
        for (final item in res)
          await _activityFromJson(item as Map<String, dynamic>),
      ];
    } on ApiException {
      activities = [];
    }
    await syncReminders();
    if (notify) notifyListeners();
  }

  /// Reschedules phone reminders from the current activities.
  Future<void> syncReminders() async {
    try {
      await reminders.sync(activities, {
        for (final r in records)
          r.id: r.title.isEmpty ? categoryName(r.category) : r.title,
      });
    } catch (_) {
      // Reminders are best effort; never block the app on them.
    }
  }

  Future<ActivityItem> createActivity({
    required String recordId,
    required String kind,
    required String title,
    String notes = '',
    String priority = 'Medium',
    DateTime? due,
    String? remindAt,
    DateTime? remindOn,
    bool alarm = false,
  }) async {
    final res = await api.post('/records/$recordId/activities', {
      'kind': kind,
      'priority': priority,
      if (due != null) 'due': _isoDate(due),
      'content':
          await _sealActivity(
              title.trim(), notes.trim(), remindAt, remindOn, alarm),
    });
    final item = await _activityFromJson(res as Map<String, dynamic>);
    activities = [...activities, item];
    notifyListeners();
    await syncReminders();
    return item;
  }

  /// Changes only what is passed. [due] null with [clearDue] removes the date.
  Future<ActivityItem> updateActivity(
    ActivityItem item, {
    String? title,
    String? notes,
    String? priority,
    DateTime? due,
    bool clearDue = false,
    String? status,
    String? remindAt,
    bool clearRemindAt = false,
    DateTime? remindOn,
    bool clearRemindOn = false,
    bool? alarm,
  }) async {
    final timeChanged = remindAt != null ||
        clearRemindAt ||
        remindOn != null ||
        clearRemindOn ||
        alarm != null;
    final res = await api.patch('/activities/${item.id}', {
      if (priority != null) 'priority': priority,
      if (clearDue) 'clear_due': true,
      if (!clearDue && due != null) 'due': _isoDate(due),
      if (status != null) 'status': status,
      if (title != null || notes != null || timeChanged)
        'content': await _sealActivity(
          (title ?? item.title).trim(),
          (notes ?? item.notes).trim(),
          clearRemindAt ? null : (remindAt ?? item.remindAt),
          clearRemindOn ? null : (remindOn ?? item.remindOn),
          alarm ?? item.alarm,
        ),
    });
    final updated = await _activityFromJson(res as Map<String, dynamic>);
    activities = [
      for (final a in activities) a.id == item.id ? updated : a,
    ];
    notifyListeners();
    await syncReminders();
    return updated;
  }

  Future<void> deleteActivity(ActivityItem item) async {
    await api.delete('/activities/${item.id}');
    activities = activities.where((a) => a.id != item.id).toList();
    notifyListeners();
    await syncReminders();
  }

  // ---------------------------------------------------------------------------
  // Guided plans
  // ---------------------------------------------------------------------------

  Future<List<FlowBlueprint>> flowBlueprints(String categoryId) async {
    final cached = _blueprints[categoryId];
    if (cached != null) return cached;
    final res = await api.get('/categories/$categoryId/flows') as List;
    return _blueprints[categoryId] = [
      for (final b in res) FlowBlueprint.fromJson(b as Map<String, dynamic>),
    ];
  }

  Future<Map<String, dynamic>> _openSealed(Object? content) async {
    if (content is! Map<String, dynamic> || _accountKeyPair == null) return {};
    try {
      final clear = await crypto.decryptBytes(
        sealed: SealedBytes.fromJson(content),
        recipientKeyPair: _accountKeyPair!,
      );
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>> _sealJson(Map<String, dynamic> payload) async {
    final (keyPair, publicKey) = _identity();
    final sealed = await crypto.encryptBytes(
      data: utf8.encode(jsonEncode(payload)),
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    return sealed.toJson();
  }

  Future<FlowStepState> _flowStepFromJson(Map<String, dynamic> s) async {
    final opened = await _openSealed(s['content']);
    final date = s['date'] as String?;
    return FlowStepState(
      index: s['index'] as int,
      status: s['status'] as String,
      date: date == null ? null : DateTime.parse(date),
      outcome: (opened['outcome'] ?? '') as String,
      person: (opened['person'] ?? '') as String,
    );
  }

  Future<FlowRunItem> _flowFromJson(Map<String, dynamic> j) async {
    final authority = await _openSealed(j['authority_content']);
    return FlowRunItem(
      id: j['id'] as String,
      recordId: j['record_id'] as String,
      variant: j['variant'] as String,
      title: j['title'] as String,
      authority: j['authority'] as bool,
      authorityNote: (authority['note'] ?? '') as String,
      steps: [
        for (final s in j['steps'] as List)
          await _flowStepFromJson(s as Map<String, dynamic>),
      ],
    );
  }

  FlowRunItem _replaceRun(FlowRunItem run) {
    final exists = flowRuns.any((r) => r.id == run.id);
    flowRuns = exists
        ? [for (final r in flowRuns) r.id == run.id ? run : r]
        : [...flowRuns, run];
    notifyListeners();
    return run;
  }

  Future<void> loadFlows({bool notify = true}) async {
    if (activeFamily == null) return;
    try {
      final res = await api.get('/families/${activeFamily!.id}/flows') as List;
      flowRuns = [
        for (final r in res) await _flowFromJson(r as Map<String, dynamic>),
      ];
    } on ApiException {
      flowRuns = [];
    }
    if (notify) notifyListeners();
  }

  Future<FlowRunItem> startFlow(String recordId, String blueprintId) async {
    final res = await api.post('/flows', {
      'record_id': recordId,
      'variant': blueprintId,
    });
    return _replaceRun(await _flowFromJson(res as Map<String, dynamic>));
  }

  /// Records who confirmed the family may act (required before step 3).
  Future<FlowRunItem> recordFlowAuthority(FlowRunItem run, String note) async {
    final res = await api.post('/flows/${run.id}/authority', {
      'authority': true,
      'content': await _sealJson({'note': note.trim()}),
    });
    return _replaceRun(await _flowFromJson(res as Map<String, dynamic>));
  }

  Future<FlowRunItem> completeFlowStep(
    FlowRunItem run,
    int index, {
    required String outcome,
    String person = '',
    DateTime? date,
  }) async {
    final res = await api.post('/flows/${run.id}/steps', {
      'step': index,
      'status': 'Completed',
      'reviewed': true,
      if (date != null) 'date': _isoDate(date),
      'content': await _sealJson({
        'outcome': outcome.trim(),
        'person': person.trim(),
      }),
    });
    return _replaceRun(await _flowFromJson(res as Map<String, dynamic>));
  }

  Future<void> deleteFlow(FlowRunItem run) async {
    await api.delete('/flows/${run.id}');
    flowRuns = flowRuns.where((r) => r.id != run.id).toList();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Notification preferences
  // ---------------------------------------------------------------------------

  Future<bool> loadEmailSummaryPreference() async {
    final res = await api.get('/me/notification-preferences') as Map<String, dynamic>;
    return res['email_summary'] as bool;
  }

  /// Sends the daily email summary now. Returns the address it went to.
  Future<String> sendTestReminderEmail() async {
    final res = await api.post('/me/reminders/test-email') as Map<String, dynamic>;
    return res['sent_to'] as String;
  }

  Future<bool> setEmailSummaryPreference(bool enabled) async {
    final res = await api.put('/me/notification-preferences', {
      'email_summary': enabled,
    }) as Map<String, dynamic>;
    return res['email_summary'] as bool;
  }

  // ---------------------------------------------------------------------------
  // People: family members and trusted contacts
  // ---------------------------------------------------------------------------

  Future<void> loadContacts({bool notify = true}) async {
    if (activeFamily == null) return;
    try {
      final res =
          await api.get('/families/${activeFamily!.id}/contacts') as List;
      contacts = [
        for (final c in res) ContactItem.fromJson(c as Map<String, dynamic>),
      ];
    } on ApiException {
      contacts = [];
    }
    if (notify) notifyListeners();
  }

  Future<ContactItem> addContact({
    required String email,
    required String name,
    required String relation,
    String relationship = '',
  }) async {
    final res = await api.post('/families/${activeFamily!.id}/contacts', {
      'email': email.trim(),
      'name': name.trim(),
      'relation': relation,
      'relationship': relationship,
    });
    final contact = ContactItem.fromJson(res as Map<String, dynamic>);
    contacts = [...contacts, contact];
    notifyListeners();
    return contact;
  }

  /// Removes them and stops everything this family shared with them.
  Future<void> removeContact(ContactItem contact) async {
    await api.delete('/families/${activeFamily!.id}/contacts/${contact.id}');
    contacts = contacts.where((c) => c.id != contact.id).toList();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Sharing (envelope re-wrap; no email is ever sent)
  // ---------------------------------------------------------------------------

  /// Who [recordId] is shared with. Empty when this user can't manage it.
  Future<List<ShareGrantItem>> loadRecordShares(String recordId) async {
    try {
      final res = await api.get('/records/$recordId/shares') as List;
      return [
        for (final s in res) ShareGrantItem.fromJson(s as Map<String, dynamic>),
      ];
    } on ApiException catch (e) {
      if (e.statusCode == 403 || e.statusCode == 404) return const [];
      rethrow;
    }
  }

  /// Shares [fieldKeys] of [record] with the Tijori account [email]. The
  /// field keys are re-wrapped for them on this device.
  Future<ShareGrantItem> shareRecord({
    required Record record,
    required String email,
    required List<String> fieldKeys,
    DateTime? expiresAt,
  }) async {
    final (keyPair, _) = _identity();
    final found = await api.post('/records/${record.id}/share-recipient', {
      'email': email.trim(),
    }) as Map<String, dynamic>;
    final recipientKey = SimplePublicKey(
      base64Decode(found['public_key'] as String),
      type: KeyPairType.x25519,
    );

    // Use the latest copy so newly added fields are included.
    final current = Record.fromJson(
      await api.get('/records/${record.id}') as Map<String, dynamic>,
    );
    final wrapped = <String, String>{};
    for (final f in current.fields) {
      if (!fieldKeys.contains(f.fieldKey) || f.wrappedDek.isEmpty) continue;
      wrapped[f.fieldKey] = await crypto.rewrapDekForRecipient(
        wrappedDek: f.wrappedDek,
        ownKeyPair: keyPair,
        recipientPublicKey: recipientKey,
      );
    }

    final res = await api.post('/shares', {
      'record_id': record.id,
      'recipient_email': found['email'],
      'field_scope': fieldKeys,
      'recipient_wrapped_deks': wrapped,
      if (expiresAt != null) 'expires_at': _isoDate(expiresAt),
    });
    return ShareGrantItem.fromJson(res as Map<String, dynamic>);
  }

  Future<void> revokeShare(String grantId) async {
    await api.delete('/shares/$grantId');
  }

  /// Shares each of [connected] with [email]: the details in [fieldKeys]
  /// for that record, or all of them when it isn't listed. Returns the
  /// records that could not be shared.
  Future<List<Record>> shareConnectedRecords({
    required List<Record> connected,
    required String email,
    DateTime? expiresAt,
    Map<String, List<String>> fieldKeys = const {},
  }) async {
    final failed = <Record>[];
    for (final record in connected) {
      final keys = fieldKeys[record.id] ??
          [for (final f in record.fields) f.fieldKey];
      if (keys.isEmpty) continue;
      try {
        await shareRecord(
          record: record,
          email: email,
          fieldKeys: keys,
          expiresAt: expiresAt,
        );
      } catch (e) {
        debugPrint('Sharing connected record failed: $e');
        failed.add(record);
      }
    }
    return failed;
  }

  /// Removes [email]'s access to the records connected to [recordId].
  Future<void> revokeConnectedShares(String recordId, String email) async {
    for (final record in connectedRecords(recordId)) {
      for (final grant in await loadRecordShares(record.id)) {
        if (grant.email.toLowerCase() == email.toLowerCase()) {
          await revokeShare(grant.id);
        }
      }
    }
  }

  /// For a record shared with me: the records connected to it that were
  /// shared with me too, decrypted on this device. Connected records that
  /// weren't shared stay hidden (the server doesn't list them).
  Future<List<SharedConnection>> loadSharedConnections(String recordId) async {
    final result = <SharedConnection>[];
    for (final link in await loadRecordLinks(recordId)) {
      try {
        final record = Record.fromJson(
          await api.get('/records/${link.otherRecordId(recordId)}')
              as Map<String, dynamic>,
        );
        final values = await decryptRecord(record);
        if (values.isEmpty) continue;
        result.add(SharedConnection(
          record: record,
          relationship: link.relationship,
          values: values,
        ));
      } on ApiException {
        // No longer shared with me.
      }
    }
    return result;
  }

  Future<List<SharedWithMeItem>> loadSharedWithMe() async {
    final res = await api.get('/shares') as List;
    return [
      for (final s in res) SharedWithMeItem.fromJson(s as Map<String, dynamic>),
    ];
  }

  /// A record someone shared with me, with only the granted fields decrypted.
  Future<Map<String, String>> openSharedRecord(String recordId) async {
    final record = Record.fromJson(
      await api.get('/records/$recordId') as Map<String, dynamic>,
    );
    return decryptRecord(record);
  }

  // ---------------------------------------------------------------------------
  // Delete account
  // ---------------------------------------------------------------------------

  /// Permanently deletes the account and everything it created, then removes
  /// this account's keys from this device and signs out. Other accounts'
  /// keys on this device are untouched.
  Future<void> deleteAccount(String password) async {
    await api.post('/me/delete-account', {
      'password': password,
      'confirm': 'DELETE',
    });
    await reminders.cancelAll().catchError((_) {});
    await store.deleteFamilyPlans().catchError((_) {});
    await store.wipeCryptoIdentity(); // scoped to this account
    await store.clearSession();
    authenticated = false;
    userId = null;
    families = [];
    activities = [];
    flowRuns = [];
    contacts = [];
    familyLinks = [];
    await logout();
  }

  // ---------------------------------------------------------------------------
  // Tijori ID + vendor inbox
  // ---------------------------------------------------------------------------

  Future<String?> loadTijoriId() async {
    final res = await api.get('/me/tijori-id') as Map<String, dynamic>;
    return res['tijori_id'] as String?;
  }

  /// Creates a Tijori ID, or replaces the current one.
  Future<String?> rotateTijoriId() async {
    final res = await api.post('/me/tijori-id') as Map<String, dynamic>;
    return res['tijori_id'] as String?;
  }

  Future<void> revokeTijoriId() async {
    await api.delete('/me/tijori-id');
  }

  Future<List<InboxItem>> loadInbox() async {
    final res = await api.get('/inbox') as List;
    return res
        .map((i) => InboxItem.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  /// Saves a delivery as a record in the active family. The server copies the
  /// sealed fields as-is; nothing is decrypted off this device.
  Future<Record> acceptDelivery(String deliveryId) async {
    if (activeFamily == null) {
      throw StateError('No active family');
    }
    final res = await api.post(
      '/inbox/$deliveryId/accept',
      {'family_id': activeFamily!.id},
    );
    final record = Record.fromJson(res as Map<String, dynamic>);
    records = [...records, record];
    notifyListeners();
    return record;
  }

  Future<void> rejectDelivery(String deliveryId) async {
    await api.post('/inbox/$deliveryId/reject');
  }

  // ---------------------------------------------------------------------------

  // Helpers

  // ---------------------------------------------------------------------------



  String _deviceName() {

    if (kIsWeb) {

      return 'Web Browser';

    }



    switch (defaultTargetPlatform) {

      case TargetPlatform.android:

        return 'Android Device';



      case TargetPlatform.iOS:

        return 'iPhone / iPad';



      case TargetPlatform.windows:

        return 'Windows PC';



      case TargetPlatform.macOS:

        return 'Mac';



      case TargetPlatform.linux:

        return 'Linux Device';



      case TargetPlatform.fuchsia:

        return 'Device';

    }

  }



  Future<void> _guard(

    Future<void> Function() action,

  ) async {

    loading = true;

    error = null;



    notifyListeners();



    try {

      await action();

    } on ApiException catch (e) {

      error = e.message;

    } catch (e) {
      // Network failures (server down, no connection) as plain language.
      final text = e.toString();
      error = text.contains('SocketException') ||
              text.contains('ClientException') ||
              text.contains('Connection refused')
          ? "Can't reach the Tijori server. Check your connection and try again."
          : text;

    } finally {

      loading = false;

      notifyListeners();

    }

  }

}
