import 'dart:async';

import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;



import 'package:cryptography/cryptography.dart';

import 'package:flutter/foundation.dart'

    hide Category;



import '../core/record_title.dart';
import '../core/door_sounds.dart';
import '../core/features.dart';
import '../core/vault_doors.dart';
import '../core/api_client.dart';
import '../core/billing_service.dart';

import '../core/app_lock.dart';

import '../core/browser_keys.dart';

import '../core/platform.dart';

import '../core/confirm_pictures.dart';

import '../core/crypto_service.dart';
import '../core/file_previews.dart';
import '../core/stream_cipher.dart';

import '../core/secure_store.dart';

import '../models/models.dart';

import '../models/record_link_models.dart';

import '../core/family_plan.dart';

import '../core/readiness.dart';
import '../core/record_tags.dart';

import '../core/push_service.dart';

import '../core/reminder_service.dart';
import '../core/update_service.dart';

import '../models/activity_models.dart';
import '../models/consent_models.dart';
import '../models/plan_models.dart';

import '../models/attachment_models.dart';

import '../models/contact_models.dart';

import '../models/device_models.dart';

import '../models/flow_models.dart';

import '../models/inbox_models.dart';
import '../models/partner_models.dart';
import '../models/support_models.dart';

import '../models/share_models.dart';

import '../models/recovery_models.dart';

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

    DoorSounds? doorSounds,

    /// Google Play (ADR-018 phase 2): the Android app passes the real one.
    PlayStoreGateway? playStore,

    /// The App Store (ADR-018 phase 5): the iPhone app passes the real one.
    PlayStoreGateway? appStore,

    /// In-app update: the Android app passes Google Play's; tests pass a
    /// whole service.
    PlayUpdater? playUpdater,
    UpdateService? updates,
  }) : doorSounds = doorSounds ?? DoorSounds() {
    this.updates =
        updates ?? UpdateService(api: api, store: store, play: playUpdater);
    final gateway = playStore ?? appStore;
    if (gateway != null) {
      billing = BillingService(
        api: api,
        gateway: gateway,
        store: playStore != null ? PlanStore.play : PlanStore.apple,
        onPlan: (json) {
          accountPlan = PlanStatus.fromJson(json);
          notifyListeners();
        },
      );
    }
    api.onDeviceRemoved = () => unawaited(_onDeviceRemoved());
    api.onWebSessionEnded = () => unawaited(_endWebSession());
    api.onPasswordChanged = () => unawaited(_onPasswordChanged());
    api.onSessionExpired = () => unawaited(_onSessionExpired());
    api.onTokensRenewed = (access, refresh) => store.saveTokens(access, refresh);
    // The door sounds choice is per device and needed before sign-in.
    unawaited(this.doorSounds.load(store));
  }



  final ApiClient api;

  /// Required and optional app updates (GET /app/version, Google Play).
  late final UpdateService updates;

  final CryptoService crypto;

  final SecureStore store;

  /// Phone reminders for Activity items (scheduled on this device).
  final ReminderService reminders = ReminderService();

  /// Server-pushed event notifications (shares, inbox deliveries).
  final PushService push = PushService();



  bool loading = false;

  String? error;



  bool authenticated = false;

  /// The vault doors that open after a sign-in or sign-up and close on
  /// the user's own sign-out (drawn by VaultDoorsLayer).
  final doors = VaultDoorsController();

  /// The doors' sounds; on unless turned off in Account.
  final DoorSounds doorSounds;

  String? userId;

  /// The signed-in person's name, for greetings.
  String displayName = '';
  String email = '';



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

  /// Whether the server sends SMS codes. While it doesn't (no DLT-approved
  /// template yet), signup asks for the email only. Assumed on until
  /// [loadAuthOptions] has asked.
  bool smsEnabled = true;

  Future<void> loadAuthOptions() async {
    try {
      final res = await api.get('/auth/options') as Map<String, dynamic>;
      final enabled = res['sms_enabled'] as bool? ?? true;
      if (enabled != smsEnabled) {
        smsEnabled = enabled;
        notifyListeners();
      }
    } catch (_) {
      // Keep asking for the mobile; a server without SMS ignores it.
    }
  }

  /// Starts signup: the server sends a code to the email, and to the mobile
  /// if one is given and SMS is on.
  /// Throws [ApiException] (e.g. 409 already registered, 429 too many tries).
  Future<SignupSession> startSignup({
    required String displayName,
    required String email,
    String? mobile,
    required String password,
  }) async {
    final res = await api.post('/auth/signup/start', {
      'display_name': displayName,
      'email': email,
      if (mobile != null) 'mobile': mobile,
      'password': password,
    }) as Map<String, dynamic>;
    // Memory only: lets the first Emergency Kit be saved without asking for
    // the password again. Cleared once the kit is saved or skipped.
    _signupPassword = password;
    return SignupSession(
      id: res['signup_id'] as String,
      email: res['email'] as String,
      mobile: res['mobile'] as String?,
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
      // ADR-015: the consents are saved with the account, in one step. If
      // that fails, no account exists and the person stays on this screen.
      final consents = await _pendingConsentEvents(session.email);
      final res = await api.post('/auth/signup/complete', {
        'signup_id': session.id,
        if (consents != null) 'consents': consents,
      });
      if (consents != null) await store.savePendingConsents(null);
      // The home screen opens the plans (ADR-018, in the app; the web can't
      // buy) and then the Emergency Kit (ADR-006) once. Set before signing
      // in: the home screen opens at the first change after sign-in and
      // looks only then. Cleared below if sign-up fails.
      pendingEmergencyKit = true;
      pendingSignupPlan = pricingEnabled && !AppPlatform.isWeb;
      pendingAppTour = true;
      await _onTokens(res as Map<String, dynamic>);
      doors.hold();
      await _bindDeviceStorageToUser();
      await _setupCryptoIdentity();
      await _afterAuth();
      unawaited(push.register(api));
    });
    if (!authenticated) {
      pendingEmergencyKit = false;
      pendingSignupPlan = false;
      pendingAppTour = false;
    }
    // Signed in: the doors open on the app. Failed: no doors.
    if (authenticated && error == null) {
      doors.open();
    } else {
      doors.cancel();
    }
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
      doors.hold();



      // Critical:

      //

      // PASSWORD IS NOT PASSED INTO CRYPTO SETUP.

      await _bindDeviceStorageToUser();

      await _setupCryptoIdentity();



      await _afterAuth();
      unawaited(push.register(api));

    });
    // Signed in: the doors open on the app. Failed: no doors.
    if (authenticated && error == null) {
      doors.open();
    } else {
      doors.cancel();
    }

  }



  Future<void> login({

    required String email,

    required String password,

    String? totp,

  }) async {

    _signingInEmail = email.trim();
    await _guard(() async {

      final res =

          await api.post(

        '/auth/login',

        {

          'email': email,

          'password': password,
          // A web sign-in ends after 12 hours (ADR-008).
          if (AppPlatform.isWeb) 'client': 'web',
          // Ties the sign-in to this device if it has keys (ADR-007).
          if (await _deviceIdFor(email) case final id?) 'device_id': id,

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
      doors.hold();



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
    // Signed in: the doors open on the app. Failed: no doors.
    if (authenticated && error == null) {
      doors.open();
    } else {
      doors.cancel();
    }
    _signingInEmail = null;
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
    api.setRefreshToken(refresh);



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
        // Made here so this device can sign itself into the device
        // list (ADR-007).
        'device_id': _newId(),

      },

    );



    final responseMap =

        response as Map<String, dynamic>;



    final deviceId =

        responseMap['device_id']

            as String;
    await _takeDeviceTokens(responseMap);



    // -----------------------------------------------------------------------

    // 8. Persist trusted-device material locally

    // -----------------------------------------------------------------------



    await store.saveCryptoVersion(2);



    // ADR-005 F3: only the copy locked with this device's key is stored.
    await store.saveDeviceWrappedUrk(
      deviceWrappedUrk.ciphertext,
      deviceWrappedUrk.nonce,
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
    displayName = (me['display_name'] ?? '') as String;
    email = (me['email'] ?? '') as String;
    store.scopeToUser(userId);
    await store.saveUserIdForEmail(email, userId!);
    sessionExpired = false;
    signedOutIdle = false;
    if (AppPlatform.isWeb) {
      webSignedInAt ??= DateTime.now();
      webLastActivity = DateTime.now();
      webSessionEnded = false;
      try {
        await browserKeys.rememberAccount(email, userId!);
      } catch (_) {
        // Storage blocked (private window): nothing is remembered.
      }
    }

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
    if (AppPlatform.isWeb) {
      return _restoreBrowserKeys(expectedPublicKey: expectedPublicKey);
    }
    try {
      final encryptedPrivate = await store.readAccountEncryptedPrivateKey();
      final privateNonce = await store.readAccountPrivateKeyNonce();
      final accountPublicB64 = await store.readAccountPublicKey();
      if (encryptedPrivate == null ||
          privateNonce == null ||
          accountPublicB64 == null) {
        return false;
      }

      // This device's key; it opens the locked copy of the root key.
      SimpleKeyPair? deviceKeyPair;
      SimplePublicKey? devicePublic;
      final devicePrivateB64 = await store.readDevicePrivateKey();
      final devicePublicB64 = await store.readDevicePublicKey();
      if (devicePrivateB64 != null && devicePublicB64 != null) {
        final pair =
            await X25519().newKeyPairFromSeed(base64Decode(devicePrivateB64));
        final pub = await pair.extractPublicKey();
        if (listEquals(pub.bytes, base64Decode(devicePublicB64))) {
          deviceKeyPair = pair;
          devicePublic = pub;
        }
      }

      // ADR-005 F3: the root key is stored only locked with the device key.
      // Older versions stored it raw: use that once, then migrate below.
      Uint8List? urkBytes;
      var legacy = false;
      final wrapped = await store.readDeviceWrappedUrk();
      if (wrapped != null && deviceKeyPair != null) {
        urkBytes = await crypto.unwrapSecretForRecipient(
          wrapped: wrapped.ciphertext,
          nonce: wrapped.nonce,
          recipientKeyPair: deviceKeyPair,
        );
      } else {
        final raw = await store.readUserRootKey();
        if (raw == null) return false;
        urkBytes = base64Decode(raw);
        legacy = true;
      }
      final urk = SecretKey(urkBytes);

      final accountPrivateBytes = await crypto.decryptSecret(
        wrappingKey: urk,
        ciphertext: encryptedPrivate,
        nonce: privateNonce,
      );
      final keyPair = await X25519().newKeyPairFromSeed(accountPrivateBytes);
      final calculatedPublic = await keyPair.extractPublicKey();
      if (!listEquals(calculatedPublic.bytes, base64Decode(accountPublicB64))) {
        throw StateError('Account encryption key validation failed');
      }
      // The keys must be this account's keys, not another user's.
      if (expectedPublicKey != null &&
          !listEquals(calculatedPublic.bytes, base64Decode(expectedPublicKey))) {
        throw StateError('Stored keys belong to a different account');
      }

      _userRootKey = urk;
      _accountKeyPair = keyPair;
      _accountPublicKey = calculatedPublic;
      _deviceKeyPair = deviceKeyPair;
      _devicePublicKey = devicePublic;

      if (legacy && deviceKeyPair != null && devicePublic != null) {
        await _migrateRootKey(urkBytes, deviceKeyPair, devicePublic);
      }
      return true;
    } catch (_) {
      _userRootKey = null;
      _accountKeyPair = null;
      _accountPublicKey = null;
      return false;
    }
  }

  /// ADR-005 F3 migration: lock the raw root key with this device's key,
  /// check the locked copy opens to the same key, and only then delete the
  /// raw key. On any failure the raw key stays and this runs again next
  /// sign-in, so nobody is locked out.
  Future<void> _migrateRootKey(
    List<int> urkBytes,
    SimpleKeyPair deviceKeyPair,
    SimplePublicKey devicePublic,
  ) async {
    try {
      final copy = await crypto.wrapSecretForRecipient(
        secretBytes: urkBytes,
        recipientPublicKey: devicePublic,
      );
      final opened = await crypto.unwrapSecretForRecipient(
        wrapped: copy.ciphertext,
        nonce: copy.nonce,
        recipientKeyPair: deviceKeyPair,
      );
      if (!listEquals(opened, urkBytes)) return;
      await store.saveDeviceWrappedUrk(copy.ciphertext, copy.nonce);
      final saved = await store.readDeviceWrappedUrk();
      if (saved?.ciphertext != copy.ciphertext) return;
      await store.deleteUserRootKey();
    } catch (_) {
      // Keep the raw key; try again next time.
    }
  }

  @visibleForTesting
  set debugRootKey(List<int> bytes) => _userRootKey = SecretKey(bytes);

  /// Tests only: use [keyPair] as this account's key.
  @visibleForTesting
  Future<void> debugUseAccountKey(SimpleKeyPair keyPair) async {
    _accountKeyPair = keyPair;
    _accountPublicKey = await keyPair.extractPublicKey();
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



  /// Keeps the consent choices made before signup for [email], until the
  /// account exists and they can be recorded.
  Future<void> rememberSignupConsent(
    String email,
    SignupConsent consent,
  ) async =>
      store.savePendingConsents(jsonEncode({
        'email': email.trim().toLowerCase(),
        'events': await consent.events(),
      }));

  // ---------------------------------------------------------------------------
  // Plans (ADR-018)
  // ---------------------------------------------------------------------------

  /// The account's plan; null until loaded, or when the server has no plans.
  PlanStatus? accountPlan;

  /// The server says plans are switched on (GET /plan/public), known before
  /// anyone signs in. Builds without TIJORI_PRICING (the web) show the
  /// trial notice at sign-up and the plan pages only while this is true.
  bool plansLive = false;

  /// Deleting the account in the Android app cancels its Google Play
  /// subscription (ADR-018 decision 11). False until the server says so.
  bool playCancelOnDelete = false;

  /// The server sells plans through Apple (ADR-018 phase 5,
  /// TIJORI_APPLE_IAP). Until it does, the iPhone app doesn't offer buying.
  bool appleIap = false;

  Future<bool> loadPlansLive() async {
    try {
      final res = await api.get('/plan/public') as Map<String, dynamic>;
      plansLive = res['enforced'] == true;
      playCancelOnDelete = res['play_cancel_on_delete'] == true;
      appleIap = res['apple_iap'] == true;
      notifyListeners();
    } catch (_) {
      // An older server, or offline: keep what we knew.
    }
    return plansLive;
  }

  /// Account → Your plan, the plans page and the upgrade sheet.
  bool get showPlans =>
      pricingEnabled || plansLive || (accountPlan?.enforced ?? false);

  /// Buying plans through Google Play (Android) or the App Store (iPhone);
  /// null where neither is available (the web, or a build without it).
  BillingService? billing;

  /// This app sells plans through Apple, and the server takes them.
  bool get sellsThroughApple => billing?.isApple == true && appleIap;

  /// The plan was bought in the other store than this app's, so it's
  /// changed or cancelled there (ADR-018 phase 5: one store at a time, so
  /// nobody pays twice). Null when nothing is in the way.
  PlanStore? get planManagedElsewhere {
    final plan = accountPlan;
    final here = billing?.store;
    if (plan == null || here == null || !plan.enforced || !plan.isStorePlan) {
      return null;
    }
    if (plan.isApple && here != PlanStore.apple) return PlanStore.apple;
    if (plan.isPlay && here != PlanStore.play) return PlanStore.play;
    return null;
  }

  /// Opens the store's purchase for [planId].
  Future<void> buyPlan(String planId) async {
    if (billing == null || planManagedElsewhere != null) return;
    final plan = accountPlan ?? await loadAccountPlan();
    if (billing!.isApple) {
      final token = plan?.appleAccountToken;
      if (!appleIap || token == null) return;
      await billing!.buy(planId, accountId: token);
      return;
    }
    final account = plan?.playAccountId;
    if (account == null) return;
    await billing!.buy(planId,
        accountId: account,
        currentPlanId: accountPlan?.isPlay == true ? accountPlan!.planId : null);
  }

  /// Starts the store once the plan is known. On iPhone only once the
  /// server sells through Apple, so nothing is sent that it would refuse.
  Future<void> _startBilling() async {
    await loadAccountPlan();
    final b = billing;
    if (b == null) return;
    if (b.isApple && !appleIap) {
      await loadPlansLive();
      if (!appleIap) return;
    }
    await b.start();
  }

  /// On iPhone, when it isn't known yet that the server sells through
  /// Apple (the check after sign-in runs in the background and may not have
  /// finished, or may have failed): asks again, and starts the App Store
  /// once it does. True when buying can go ahead.
  Future<bool> ensureAppleSelling() async {
    final b = billing;
    if (b == null || !b.isApple) return false;
    if (!appleIap) await loadPlansLive();
    if (!appleIap) return false;
    await loadAccountPlan();
    await b.start();
    return true;
  }

  Future<PlanStatus?> loadAccountPlan() async {
    try {
      final res = await api.get('/plan') as Map<String, dynamic>;
      accountPlan = PlanStatus.fromJson(res);
      notifyListeners();
    } catch (_) {
      // An older server without plans: nothing to show.
    }
    return accountPlan;
  }

  /// The grace period's records and files (ADR-018 phase 3).
  Future<GraceView> loadGrace() async =>
      GraceView.fromJson(await api.get('/plan/grace') as Map<String, dynamic>);

  /// Saves which records and files to keep; the server checks them.
  Future<GraceView> saveKeepChoices(
      Iterable<String> records, Iterable<String> files) async {
    final res = await api.put('/plan/keep', {
      'records': records.toList(),
      'files': files.toList(),
    }) as Map<String, dynamic>;
    await loadAccountPlan();
    await loadRecords();
    return GraceView.fromJson(res);
  }

  /// What moving to [planId] would delete, for the downgrade warning.
  Future<AtRisk> previewPlan(String planId) async => AtRisk.fromJson(
      await api.get('/plan/preview?plan=${Uri.encodeQueryComponent(planId)}')
          as Map<String, dynamic>);

  /// Every record in [familyId] this user can read (for Download my data
  /// and "Choose what to keep", across families, not just the open one).
  Future<List<Record>> recordsInFamily(String familyId) async => [
        for (final r in await api.get('/families/$familyId/records') as List)
          Record.fromJson(r as Map<String, dynamic>),
      ];

  // ---------------------------------------------------------------------------
  // Your consents (ADR-015)
  // ---------------------------------------------------------------------------

  /// Where each consent stands now.
  Future<List<ConsentStatus>> loadConsentStatus() async => [
        for (final j in await api.get('/consent/status') as List)
          ConsentStatus.fromJson(j as Map<String, dynamic>),
      ];

  /// This account's consent history, newest first.
  Future<List<ConsentEvent>> loadConsentHistory() async => [
        for (final j in await api.get('/consent') as List)
          ConsentEvent.fromJson(j as Map<String, dynamic>),
      ];

  /// Records a choice made in "Your consents". Throws if it couldn't be
  /// saved: the screen then keeps the old state (save first).
  Future<void> recordConsent({
    required String purpose,
    required String action,
    required String affirmativeAction,
  }) async {
    await api.post('/consent', {
      'purpose': purpose,
      'action': action,
      'notice_version': consentNoticeVersion,
      'notice_hash': await privacyNoticeHash(),
      'affirmative_action': affirmativeAction,
    });
  }

  /// "I understand" on the trial notice (ADR-018 amendment, 2026-12-23).
  /// Throws if it couldn't be saved: the plan screen then stays (save first).
  Future<void> acknowledgeTrialNotice() async {
    await api.post('/consent', {
      'purpose': 'trial_notice',
      'action': 'granted',
      'notice_version': trialNoticeVersion,
      'notice_hash': await trialNoticeHash(),
      'affirmative_action': 'tapped_button',
    });
  }

  /// On the free trial with plans on, and the trial notice not yet
  /// acknowledged: the plan screen opens again until it is, or until a paid
  /// plan is chosen. False when unsure (offline, an older server).
  Future<bool> trialNoticeOutstanding() async {
    if (!pricingEnabled || AppPlatform.isWeb) return false;
    try {
      final plan = await loadAccountPlan();
      if (plan == null || !plan.enforced || !plan.isTrial) return false;
      final status = await loadConsentStatus();
      return !status.any((s) => s.purpose == 'trial_notice');
    } catch (_) {
      return false;
    }
  }

  /// The consent events remembered for [email] (ADR-015), or null.
  Future<List<Map<String, dynamic>>?> _pendingConsentEvents(
      String email) async {
    final raw = await store.readPendingConsents();
    if (raw == null) return null;
    final saved = jsonDecode(raw) as Map<String, dynamic>;
    if (saved['email'] != email.trim().toLowerCase()) return null;
    final events = saved['events'];
    if (events is List) {
      return [for (final e in events) (e as Map).cast<String, dynamic>()];
    }
    // Saved by an older version of the app: purpose -> grant/decline.
    final records = (saved['records'] as Map? ?? const {}).cast<String, String>();
    return [
      for (final MapEntry(key: purpose, value: action) in records.entries)
        {
          'purpose': purpose,
          'notice_version': consentNoticeVersion,
          'action': action,
        },
    ];
  }

  /// Records consents remembered for [email] that weren't saved with the
  /// account (accounts made without the verified signup). On failure they
  /// stay for the next sign-in.
  Future<void> _recordPendingConsents(String email) async {
    try {
      final events = await _pendingConsentEvents(email);
      if (events == null) return;
      for (final event in events) {
        await api.post('/consent', event);
      }
      await store.savePendingConsents(null);
    } catch (e) {
      debugPrint('Recording signup consent failed; will retry: $e');
    }
  }

  Future<void> _afterAuth() async {

    final me =

        await api.get(

      '/auth/me',

    ) as Map<String, dynamic>;



    userId =

        me['id'] as String;



    _signingInEmail = null;
    // Consents chosen before signup, recorded now the account exists (or
    // retried from an earlier sign-in that couldn't send them).
    await _recordPendingConsents((me['email'] ?? '') as String);
    // Without this device's keys nothing of the family is loaded or shown:
    // only the unlock screen (link with the phone, or a backup code).
    if (cryptoRecoveryRequired) {
      await loadBackupCodeStatus(notify: false);
      return;
    }

    await loadCategories();
    if (pricingEnabled) {
      unawaited(_startBilling());
    } else {
      // No buying here (the web), but the grace banner still shows when
      // the server says records are waiting to be deleted (ADR-018 phase 3).
      unawaited(loadAccountPlan());
    }

    await loadFamilies();
    await loadBackupCodeStatus(notify: false);
    passwordChecks = PasswordChecks.decode(await store.readPasswordChecks());
    await _syncDeviceList();

  }



  // ---------------------------------------------------------------------------

  // Logout

  // ---------------------------------------------------------------------------



  /// Signs out on this device. [keepAlerts] is for the automatic sign-out
  /// (15 minutes away, or the sign-in ran out): the person's reminders and
  /// notifications keep coming until someone signs in here again. Signing
  /// out by choice clears them.
  Future<void> logout({bool keepAlerts = false}) async {
    doors.cancel();
    if (AppPlatform.isWeb) {
      await store.wipeCryptoIdentity();
      webTrusted = false;
      webSignedInAt = null;
    }
    if (!keepAlerts || AppPlatform.isWeb) {
      // Reminders show decrypted titles: never leave them for the next user.
      await reminders.cancelAll().catchError((_) {});

      // While still signed in: stop this device getting this user's pushes.
      await push.unregister(api);
    }

    FilePreviews.clear();
    api.setToken(null);



    // IMPORTANT:

    //

    // Do NOT wipe encryption keys during ordinary logout.

    await store.clearSession();



    authenticated = false;

    userId = null;
    displayName = '';
    email = '';



    categories = [];

    families = [];

    records = [];
    sharedInFamily = [];
    _fieldCache.clear();
    plan = FamilyPlan();
    // Decrypted task, instruction and contact text must not outlive the
    // session.
    activities = [];
    assignedToMe = [];
    instructions = {};
    checkins = {};
    contacts = [];
    contactDetails = {};
    _fileSenders.clear();

    activeFamily = null;



    // Clear in-memory sensitive cryptographic material.

    _userRootKey = null;

    _accountKeyPair = null;

    _accountPublicKey = null;

    _deviceKeyPair = null;

    _devicePublicKey = null;



    recoveryKeyForBackup = null;
    cryptoRecoveryRequired = false;
    backupCodes = null;
    pendingEmergencyKit = false;
    pendingSignupPlan = false;
    pendingAppTour = false;
    _signupPassword = null;
    _pendingEnrolment = null;
    locked = false;
    revealAllowed = false;
    passwordChecks = const PasswordChecks();
    _unlockFailures = 0;
    _wentAway = null;
    changedKeys = {};
    _signingKeyPair = null;
    _signingPublicKey = null;
    deviceListUnverified = false;
    store.scopeToUser(null);
    notifyListeners();

  }



  /// Explicitly remove this trusted device.

  ///

  /// Later this should first revoke the device on the backend, then wipe local

  /// cryptographic material.

  Future<void> wipeThisDevice() async {

    FilePreviews.clear();
    api.setToken(null);



    await store.wipeAll();



    authenticated = false;

    userId = null;
    displayName = '';
    email = '';



    _userRootKey = null;

    _accountKeyPair = null;

    _accountPublicKey = null;

    _deviceKeyPair = null;

    _devicePublicKey = null;



    categories = [];

    families = [];

    records = [];
    sharedInFamily = [];
    _fieldCache.clear();
    plan = FamilyPlan();
    // Decrypted task, instruction and contact text must not outlive the
    // session.
    activities = [];
    assignedToMe = [];
    instructions = {};
    checkins = {};
    contacts = [];
    contactDetails = {};
    _fileSenders.clear();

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



    // Keep the family on screen if it's still listed; otherwise start in
    // the user's own family, and only then in one that shares with them.
    activeFamily =
        families.where((f) => f.id == activeFamily?.id).firstOrNull ??
            families.where((f) => !f.isGuest).firstOrNull ??
            families.firstOrNull;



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
    _fieldCache.clear();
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
    if (activeFamily!.isGuest) {
      // Someone else's family: only what they shared with me. Their people,
      // tasks, plans and links are not mine to see.
      plan = FamilyPlan();
      familyLinks = [];
      activities = [];
      flowRuns = [];
      contacts = [];
      contactDetails = {};
      _fileSenders.clear();
      instructions = {};
      checkins = {};
      notifyListeners();
      return;
    }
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



  /// The categories offered in lists, pickers and maps: all of them minus
  /// the ones switched off in features.dart. Look up an existing record's
  /// category in [categories], which still has every one.
  List<Category> get visibleCategories => [
        for (final c in categories)
          if (!hiddenCategoryIds.contains(c.id)) c,
      ];

  /// Display name for a category id, falling back to the id itself.
  String categoryName(String categoryId) {
    for (final category in categories) {
      if (category.id == categoryId) return category.name;
    }
    return categoryId;
  }

  /// Records in [categoryId] that family members shared with me.
  List<Record> sharedForCategory(String categoryId) =>
      [
        for (final r in sharedInFamily)
          if (shownCategory(r.category) == categoryId) r
      ];

  List<Record> recordsForCategory(

    String categoryId,

  ) {

    return records

        .where(

          (r) =>

              shownCategory(r.category) ==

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

    /// Save into this family instead of the active one (e.g. approving a
    /// partner's document into another family, ADR-017).
    String? familyId,

  }) async {

    final family = familyId == null
        ? activeFamily
        : families.where((f) => f.id == familyId).firstOrNull;
    if (family == null) {

      throw StateError(

        'No active family',

      );

    }
    if (family.isGuest) {
      throw StateError(
        "You can only view what the ${family.name} family shared with "
        'you. Switch to your own family to add records.',
      );
    }



    if (_accountKeyPair == null ||

        _accountPublicKey == null) {

      throw StateError(

        'Encryption identity unavailable. '

        'Recover this device before creating records.',

      );

    }



    // Made here so each value can be bound to its record (ADR-005 F2).
    final recordId = _newId();
    final encryptedFields = <Map<String, dynamic>>[];
    for (final entry in fieldValues.entries) {
      if (entry.value.trim().isEmpty) continue;
      final encrypted = await crypto.encryptField(
        recordId: recordId,
        fieldKey: entry.key,
        plaintext: entry.value,
        recipientPublicKey: _accountPublicKey!,
        senderKeyPair: _accountKeyPair!,
      );
      encryptedFields.add(encrypted.toJson());
    }

    final res = await api.post('/records', {
      'id': recordId,
      'family_id': family.id,
      'category': categoryId,
      'subtype_meta': subtype,
      'title_meta': title,
      'fields': encryptedFields,
    });

    final record =

        Record.fromJson(

      res as Map<String, dynamic>,

    );



    // Only the active family's records are listed here.
    if (family.id == activeFamily?.id) {
      records = [
        ...records,
        record,
      ];
    }



    notifyListeners();



    return record;

  }



  /// What a value that can't be opened shows.
  static const unreadableValue = '•••• (unable to decrypt)';

  /// Decrypt readable record fields locally. Each value must have been
  /// written by the record's owner and sit where it was put (ADR-005 F2).
  Future<Map<String, String>> decryptRecord(Record record) async {
    final (keyPair, _) = _identity();
    final senders = await _ownerSenders(
        record.ownerUserId, record.ownerPublicKey,
        name: record.ownerName);
    final output = <String, String>{};
    for (final field in record.fields) {
      if (field.wrappedDek.isEmpty) continue;
      try {
        output[field.fieldKey] = await crypto.decryptField(
          recordId: record.id,
          field: field,
          recipientKeyPair: keyPair,
          senders: senders,
        );
      } catch (_) {
        output[field.fieldKey] = unreadableValue;
      }
    }
    return output;
  }

  /// One detail of each record, read on this device for filters (e.g. whose
  /// a record is). Kept in memory only and cleared on lock, sign-out and
  /// family switch. The nonce spots a value that was edited since.
  final Map<String, (String, String)> _fieldCache = {};

  /// [record]'s [fieldKey] value ('' when it has none), or null when this
  /// device can't open it.
  Future<String?> readRecordField(Record record, String fieldKey) async {
    final field =
        record.fields.where((f) => f.fieldKey == fieldKey).firstOrNull;
    if (field == null || field.wrappedDek.isEmpty) return '';
    final cacheKey = '${record.id}|$fieldKey';
    final cached = _fieldCache[cacheKey];
    if (cached != null && cached.$1 == field.nonce) return cached.$2;
    try {
      final (keyPair, _) = _identity();
      final senders = await _ownerSenders(
          record.ownerUserId, record.ownerPublicKey,
          name: record.ownerName);
      final value = (await crypto.decryptField(
        recordId: record.id,
        field: field,
        recipientKeyPair: keyPair,
        senders: senders,
      ))
          .trim();
      _fieldCache[cacheKey] = (field.nonce, value);
      return value;
    } catch (_) {
      return null;
    }
  }

  /// Every tag used on records in the active family that this device can
  /// open, for suggestions and filters. Read on this device only.
  Future<List<String>> familyTags() async => allTags([
        for (final r in [...records, ...sharedInFamily])
          parseTags(await readRecordField(r, tagsField)),
      ]);

  /// A vendor delivery's fields, for review in the inbox. Vendors have no
  /// registered key, so these are shown as unverified.
  /// [deliveryId]: envelope v2 values are bound to their delivery (ADR-017).
  Future<Map<String, String>> openDeliveryFields(
      List<EncryptedField> fields, {String? deliveryId}) async {
    final (keyPair, _) = _identity();
    final output = <String, String>{};
    for (final field in fields) {
      if (field.wrappedDek.isEmpty) continue;
      try {
        output[field.fieldKey] = utf8.decode(await crypto.openUnverifiedDelivery(
          sealed: SealedBytes(
            ciphertext: field.ciphertext,
            nonce: field.nonce,
            wrappedDek: field.wrappedDek,
          ),
          recipientKeyPair: keyPair,
          context: deliveryId == null
              ? null
              : SealContext.deliveryField(deliveryId, field.fieldKey),
        ));
      } catch (_) {
        output[field.fieldKey] = unreadableValue;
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
    final id = _newId();
    final name = await crypto.encryptBytes(
      data: utf8.encode(fileName),
      context: SealContext.attachment(recordId, id, 'name'),
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    final content = await crypto.encryptBytes(
      data: bytes,
      context: SealContext.attachment(recordId, id, 'content'),
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    final res = await api.post('/records/$recordId/attachments', {
      'id': id,
      'kind': kind,
      'mime_type': mimeType,
      'size_bytes': bytes.length,
      'name': name.toJson(),
      'content': content.toJson(),
    }) as Map<String, dynamic>;
    final item = await _attachmentFromJson(res, keyPair, [publicKey]);
    // Shared with everyone the record is already shared with (ADR-013 2b).
    await _shareNewFile(item);
    return item;
  }

  /// Set when a file was saved but couldn't be shared with everyone the
  /// record is shared with (ADR-013); null when it was, or nothing to do.
  String? lastFileShareProblem;

  /// Shares a newly added file with the record's existing recipients: its
  /// keys are re-wrapped to each on this device. A failure leaves the file
  /// saved and sets [lastFileShareProblem].
  Future<void> _shareNewFile(AttachmentItem item) async {
    lastFileShareProblem = null;
    try {
      final shares = await loadRecordShares(item.recordId);
      if (shares.isEmpty) return;
      final (keyPair, _) = _identity();
      final wraps = <Map<String, String>>[];
      var missed = 0;
      for (final s in shares) {
        final theirs = s.recipientUserId.isEmpty || s.recipientPublicKey.isEmpty
            ? null
            : await _pinnedKey('user:${s.recipientUserId}', s.recipientPublicKey,
                name: s.email);
        if (theirs == null) {
          missed++;
          continue;
        }
        wraps.add({
          'grant_id': s.id,
          ...await _wrapFileFor(item, keyPair, theirs),
        });
      }
      if (wraps.isNotEmpty) {
        await api.post('/attachments/${item.id}/share-wraps', {'wraps': wraps});
      }
      if (missed > 0) {
        lastFileShareProblem = "Saved, but not shared with $missed "
            "${missed == 1 ? 'person' : 'people'} who can see this record.";
      }
    } catch (e) {
      debugPrint('Sharing a new file failed: $e');
      lastFileShareProblem =
          "Saved, but couldn't share it with the people who can see this "
          'record. Open Share to try again.';
    }
  }

  /// [item]'s name and content keys, re-wrapped to [recipient] on this
  /// device (ADR-013). Only works for files this user can open.
  Future<Map<String, String>> _wrapFileFor(AttachmentItem item,
      SimpleKeyPair keyPair, SimplePublicKey recipient) async {
    if (item.nameWrappedDek.isEmpty || item.contentWrappedDek.isEmpty) {
      throw StateError('This file has no key to share');
    }
    Future<String> rewrap(String wrapped, String part) =>
        crypto.rewrapDekForRecipient(
          wrappedDek: wrapped,
          context: SealContext.attachment(item.recordId, item.id, part),
          ownKeyPair: keyPair,
          recipientPublicKey: recipient,
        );
    return {
      'name_wrapped_dek': await rewrap(item.nameWrappedDek, 'name'),
      'content_wrapped_dek': await rewrap(item.contentWrappedDek, 'content'),
    };
  }

  Future<AttachmentItem> _attachmentFromJson(
    Map<String, dynamic> json,
    SimpleKeyPair keyPair,
    List<SimplePublicKey> senders,
  ) async {
    String name;
    try {
      name = utf8.decode(await crypto.decryptBytes(
        sealed: SealedBytes.fromJson(json['name'] as Map<String, dynamic>),
        context: SealContext.attachment(
            json['record_id'] as String, json['id'] as String, 'name'),
        recipientKeyPair: keyPair,
        // Files are written by the record's owner (shared ones re-wrapped
        // to this user by the owner's device, ADR-013).
        senders: senders,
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
      nameWrappedDek:
          ((json['name'] as Map<String, dynamic>)['wrapped_dek'] ?? '') as String,
      contentWrappedDek: (json['content_wrapped_dek'] ?? '') as String,
      contentFormat: (json['content_format'] ?? 'whole-v1') as String,
      chunkCount: (json['chunk_count'] ?? 0) as int,
      streamHeader: (json['stream_header'] ?? '') as String,
    );
  }

  /// Who may have written a record's files: its owner (pinned key), so a
  /// file shared with this user is checked to come from them.
  final Map<String, List<SimplePublicKey>> _fileSenders = {};

  Future<List<SimplePublicKey>> _sendersForFiles(
      String recordId, Record? record) async {
    if (_fileSenders[recordId] case final known?) return known;
    final r = record ??
        Record.fromJson(
            await api.get('/records/$recordId') as Map<String, dynamic>);
    final senders =
        await _ownerSenders(r.ownerUserId, r.ownerPublicKey, name: r.ownerName);
    if (senders.isNotEmpty) _fileSenders[recordId] = senders;
    return senders;
  }

  /// The record's files this user can see: all of them for its owner, the
  /// shared ones for a share recipient (ADR-013).
  Future<List<AttachmentItem>> loadAttachments(String recordId,
      {Record? record}) async {
    final (keyPair, _) = _identity();
    final res = await api.get('/records/$recordId/attachments') as List;
    if (res.isEmpty) return const [];
    final senders = await _sendersForFiles(recordId, record);
    return [
      for (final item in res)
        await _attachmentFromJson(
            item as Map<String, dynamic>, keyPair, senders),
    ];
  }

  /// How many files a record has, without opening them (the record page's
  /// Documents button).
  Future<int> countAttachments(String recordId) async =>
      (await api.get('/records/$recordId/attachments') as List).length;

  /// Downloads and decrypts an attachment's content on this device. A
  /// stream file (ADR-023) is returned only once every chunk has opened.
  Future<Uint8List> downloadAttachment(AttachmentItem item) async {
    if (item.isStream) {
      final out = BytesBuilder(copy: false);
      await downloadStreamAttachment(item, (piece) async => out.add(piece));
      return out.takeBytes();
    }
    final (keyPair, _) = _identity();
    final res = await api.get('/attachments/${item.id}/content')
        as Map<String, dynamic>;
    return crypto.decryptBytes(
      sealed: SealedBytes.fromJson(res['content'] as Map<String, dynamic>),
      context: SealContext.attachment(item.recordId, item.id, 'content'),
      recipientKeyPair: keyPair,
      senders: await _sendersForFiles(item.recordId, null),
    );
  }

  Future<void> deleteAttachment(String attachmentId) async {
    await api.delete('/attachments/$attachmentId');
  }

  // ---------------------------------------------------------------------------
  // Files encrypted in chunks (ADR-023, "Tijori stream v1")
  // ---------------------------------------------------------------------------

  /// Whether new files on a record in [category] are encrypted in chunks
  /// (up to [streamFileMaxBytes]): every category where the build has them
  /// on. The server can still refuse a category; see [uploadStreamAttachment].
  bool streamFilesFor(String category) =>
      streamFilesOverride ?? streamFilesEnabled;

  /// Lets tests turn chunked files on or off without a build define.
  @visibleForTesting
  bool? streamFilesOverride;

  /// Encrypts a file chunk by chunk on this device and uploads each chunk
  /// as it is ready, so the whole file is never in memory. [open] reads the
  /// file from the start; [size] is its length in bytes. A dropped chunk is
  /// sent again (the server keeps the ones that arrived). Throws
  /// [StreamFilesUnavailable] when the server doesn't take chunked files
  /// here, before anything is uploaded.
  Future<AttachmentItem> uploadStreamAttachment({
    required String recordId,
    required int size,
    required Stream<List<int>> Function() open,
    required String fileName,
    required String mimeType,
    String kind = 'document',
    void Function(double done)? onProgress,
    void Function(int seconds)? onRetry,
  }) async {
    if (size > streamFileMaxBytes) {
      throw StateError('Files must be 200 MB or smaller');
    }
    final (keyPair, publicKey) = _identity();
    final id = _newId();
    final name = await crypto.encryptBytes(
      data: utf8.encode(fileName),
      context: SealContext.attachment(recordId, id, 'name'),
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    final started = await crypto.startStreamFile(
      context: SealContext.attachment(recordId, id, 'content'),
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    final Map<String, dynamic> session;
    try {
      session = await api.post('/records/$recordId/attachments/uploads', {
        'id': id,
        'kind': kind,
        'mime_type': mimeType,
        'size_bytes': size,
        'name': name.toJson(),
        'content_wrapped_dek': started.wrappedDek,
        'stream_header': base64Encode(started.sealer.header),
        'chunk_size': streamChunkSize,
      }) as Map<String, dynamic>;
    } on ApiException catch (e) {
      // Switched off on the server (404) or not for this category (409).
      if (e.statusCode == 404 || e.statusCode == 409) {
        throw const StreamFilesUnavailable();
      }
      rethrow;
    }
    final uploadId = session['upload_id'] as String;
    final count = streamChunkCount(size);
    try {
      var index = 0;
      await for (final piece in rechunk(open())) {
        if (index >= count ||
            piece.length != streamPlainChunkLength(size, index)) {
          throw StateError('The file changed while reading');
        }
        final sealed =
            await started.sealer.sealNext(piece, last: index == count - 1);
        await _sendChunk(uploadId, index, sealed, onRetry: onRetry);
        index++;
        onProgress?.call(index / count);
      }
      if (index != count || !started.sealer.finished) {
        throw StateError('The file changed while reading');
      }
      final res = await _withRetries(
          () => api.post('/attachments/uploads/$uploadId/complete'),
          onRetry: onRetry);
      final item =
          await _attachmentFromJson(res as Map<String, dynamic>, keyPair, [publicKey]);
      await _shareNewFile(item);
      return item;
    } catch (_) {
      // Nothing half-uploaded is kept (the server also drops it in 24 h).
      try {
        await api.delete('/attachments/uploads/$uploadId');
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _sendChunk(String uploadId, int index, Uint8List data,
          {void Function(int seconds)? onRetry}) =>
      _withRetries(
          () => api.putBytes(
              '/attachments/uploads/$uploadId/chunks/$index', data),
          onRetry: onRetry);

  /// Tries [send] again after a dropped connection or a server hiccup (up
  /// to about a minute), so a weak signal doesn't restart a big upload.
  /// Refusals (4xx) are not retried. [onRetry] hears how many seconds until
  /// the next try, so the progress panel can say so.
  Future<T> _withRetries<T>(Future<T> Function() send,
      {void Function(int seconds)? onRetry}) async {
    const waits = [1, 2, 4, 8, 15, 30];
    for (var attempt = 0;; attempt++) {
      try {
        return await send();
      } on ApiException catch (e) {
        if (e.statusCode < 500 || attempt >= waits.length) rethrow;
      } catch (e) {
        if (attempt >= waits.length) rethrow;
      }
      onRetry?.call(waits[attempt]);
      await Future<void>.delayed(Duration(seconds: waits[attempt]));
    }
  }

  /// Downloads a stream file chunk by chunk, checking each, and hands the
  /// opened pieces to [sink] in order. Throws [StreamFileException] if any
  /// chunk fails or the file doesn't end where it should: the caller must
  /// then throw away everything [sink] received.
  Future<void> downloadStreamAttachment(
    AttachmentItem item,
    Future<void> Function(Uint8List piece) sink, {
    void Function(double done)? onProgress,
    void Function(int seconds)? onRetry,
  }) async {
    final (keyPair, _) = _identity();
    final res = await api.get('/attachments/${item.id}/content')
        as Map<String, dynamic>;
    if (res['content_format'] != 'stream-v1') {
      throw const StreamFileException('Not a stream file');
    }
    final opener = await crypto.openStreamFile(
      wrappedDek: res['content_wrapped_dek'] as String,
      header: base64Decode(res['stream_header'] as String),
      context: SealContext.attachment(item.recordId, item.id, 'content'),
      recipientKeyPair: keyPair,
      senders: await _sendersForFiles(item.recordId, null),
    );
    // The server's count is only a hint: a wrong one fails at the chunk
    // wrongly expected to be the last.
    final count = res['chunk_count'] as int;
    if (count < 1 || count > streamChunkCount(streamFileMaxBytes)) {
      throw const StreamFileException('Bad chunk count');
    }
    for (var i = 0; i < count; i++) {
      final chunk = await _withRetries(
          () => api.getBytes('/attachments/${item.id}/chunks/$i'),
          onRetry: onRetry);
      await sink(await opener.openNext(chunk, last: i == count - 1));
      onProgress?.call((i + 1) / count);
    }
    opener.ensureFinished();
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
            recordId: recordId,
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
            recordId: record.id,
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
    final recordId = json['record_id'] as String;
    final activityId = json['id'] as String;
    // Written by me, the record's owner, or the person it's assigned to.
    final senders = await _activitySenders(json);
    if (content is Map<String, dynamic> && _accountKeyPair != null) {
      try {
        final clear = await crypto.decryptBytes(
          sealed: SealedBytes.fromJson(content),
          context: SealContext.activity(recordId, activityId, 'content'),
          recipientKeyPair: _accountKeyPair!,
          senders: senders,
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
    final evidenceSealed = json['evidence'];
    final evidence = (await _openSealed(evidenceSealed,
            context: SealContext.activity(recordId, activityId, 'evidence'),
            senders: senders))['note'] as String? ??
        '';
    List<String> strings(Object? v) =>
        v is List ? [for (final x in v) x.toString()] : const [];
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
      stage: (json['stage'] ?? '') as String,
      instructionId: json['instruction_id'] as String?,
      stepOrder: (json['step_order'] ?? 0) as int,
      assigneeUserId: json['assignee_user_id'] as String?,
      assigneeName: (json['assignee_name'] ?? '') as String,
      assigneeEmail: (json['assignee_email'] ?? '') as String,
      helperContactId: json['helper_contact_id'] as String?,
      requires: strings(json['requires']),
      reviewed: strings(json['reviewed']),
      evidence: evidence,
      approvedBy: json['approved_by'] as String?,
      ownerUserId: (json['owner_user_id'] ?? '') as String,
      ownerPublicKey: (json['owner_public_key'] ?? '') as String,
      assigneePublicKey: (json['assignee_public_key'] ?? '') as String,
      mine: (json['mine'] ?? true) as bool,
      recordTitle: (json['record_title'] ?? '') as String,
      recordCategory: (json['record_category'] ?? '') as String,
      ownerName: (json['owner_name'] ?? '') as String,
      contentWrappedDek: content is Map<String, dynamic>
          ? (content['wrapped_dek'] ?? '') as String
          : '',
      evidenceWrappedDek: evidenceSealed is Map<String, dynamic>
          ? (evidenceSealed['wrapped_dek'] ?? '') as String
          : '',
    );
  }

  Future<Map<String, dynamic>> _sealActivity(
    String recordId,
    String activityId,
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
      context: SealContext.activity(recordId, activityId, 'content'),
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
    await loadWorkflow(notify: false);
    await syncReminders();
    if (notify) notifyListeners();
  }

  /// Reschedules phone reminders from the current activities.
  Future<void> syncReminders() async {
    try {
      await reminders.sync(activities, {
        for (final r in records)
          r.id: recordTitle(r, categoryName: categoryName(r.category)),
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
    final id = _newId();
    final res = await api.post('/records/$recordId/activities', {
      'id': id,
      'kind': kind,
      'priority': priority,
      if (due != null) 'due': _isoDate(due),
      'content': await _sealActivity(recordId, id, title.trim(), notes.trim(),
          remindAt, remindOn, alarm),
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
          item.recordId,
          item.id,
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

  /// Permanently deletes one of my records and everything tied to it on the
  /// server (details, files, tasks, plans, links, shares). Owner only.
  Future<void> deleteRecord(Record record) async {
    await api.delete('/records/${record.id}');
    final id = record.id;
    records = [for (final r in records) if (r.id != id) r];
    activities = [for (final a in activities) if (a.recordId != id) a];
    flowRuns = [for (final f in flowRuns) if (f.recordId != id) f];
    familyLinks = [
      for (final l in familyLinks)
        if (l.fromRecord != id && l.toRecord != id) l,
    ];
    instructions.remove(id);
    notifyListeners();
    await syncReminders();
  }

  // ---------------------------------------------------------------------------
  // Recovery: backup codes and the Emergency Kit (ADR-006)
  // ---------------------------------------------------------------------------

  /// How many backup codes are left; null until loaded or on an older server.
  BackupCodeStatus? backupCodes;

  /// True right after signup: the home screen opens the Emergency Kit once.
  bool pendingEmergencyKit = false;

  /// True right after signup in the app: "Choose your plan" opens once,
  /// before the Emergency Kit. Memory only: if the app is closed, they stay
  /// on the free trial and choose later in More → Your plan.
  bool pendingSignupPlan = false;

  void finishSignupPlan() {
    if (!pendingSignupPlan) return;
    pendingSignupPlan = false;
    notifyListeners();
  }

  /// True right after signup: the app tour runs once, after the Emergency
  /// Kit. Memory only: if the app is closed first, Account → "Take the app
  /// tour" still has it.
  bool pendingAppTour = false;

  /// Asks the home screen to run the app tour (Account → Take the app tour).
  final tourRequests = ValueNotifier<int>(0);

  void requestAppTour() => tourRequests.value++;

  /// The password typed at signup, in memory only (see [startSignup]).
  String? _signupPassword;
  String? get signupPassword => _signupPassword;

  /// No usable kit on an account whose keys are on this device.
  bool get needsEmergencyKit =>
      authenticated &&
      !cryptoRecoveryRequired &&
      (backupCodes?.none ?? false);

  /// The signup kit was saved or skipped: forget the password.
  void finishSignupKit() {
    pendingEmergencyKit = false;
    _signupPassword = null;
    notifyListeners();
  }

  Future<void> loadBackupCodeStatus({bool notify = true}) async {
    try {
      backupCodes = BackupCodeStatus.fromJson(
          await api.get('/crypto/recovery-codes/status')
              as Map<String, dynamic>);
    } catch (_) {
      backupCodes = null; // older server, or offline: no banner
    }
    if (notify) notifyListeners();
  }

  /// Makes 10 new backup codes and replaces any old ones (they stop
  /// working). The root key is locked with each code on this device; only
  /// one-way lookup IDs and the locked copies are sent. The codes are
  /// returned to show once and are not kept.
  Future<List<String>> createBackupCodes(String password) async {
    final uid = userId;
    final urk = _userRootKey;
    if (uid == null || urk == null) {
      throw StateError("This device doesn't hold your encryption keys.");
    }
    final rootKey = await urk.extractBytes();
    final codes = [for (var i = 0; i < 10; i++) crypto.generateBackupCode()];
    final payload = <Map<String, String>>[];
    for (final code in codes) {
      final copy = await crypto.lockRootKeyWithBackupCode(
          code: code, userId: uid, rootKey: rootKey);
      payload.add({
        'lookup_id': await crypto.backupCodeLookupId(code, uid),
        'wrapped_urk': copy.ciphertext,
        'nonce': copy.nonce,
      });
    }
    final res = await api.put('/crypto/recovery-codes', {
      'password': password,
      'codes': payload,
    });
    backupCodes = BackupCodeStatus.fromJson(res as Map<String, dynamic>);
    notifyListeners();
    return codes;
  }

  // ---------------------------------------------------------------------------
  // Recovery on a new device with a backup code (ADR-006)
  // ---------------------------------------------------------------------------

  /// Step 1: the server sends a code to the verified email, and one to the
  /// mobile while SMS is on.
  Future<RecoveryStart> startDeviceRecovery() async => RecoveryStart.fromJson(
      await api.post('/recovery/start', const <String, dynamic>{})
          as Map<String, dynamic>);

  /// Step 2: the codes right → a recovery token (valid 10 minutes).
  /// [mobileCode] is null when no SMS code was sent.
  Future<String> verifyDeviceRecovery({
    required String recoveryId,
    required String emailCode,
    String? mobileCode,
  }) async {
    final res = await api.post('/recovery/verify', {
      'recovery_id': recoveryId,
      'email_otp': emailCode.trim(),
      if (mobileCode != null) 'mobile_otp': mobileCode.trim(),
    }) as Map<String, dynamic>;
    return res['recovery_token'] as String;
  }

  /// Enrolment still to send after [recoverWithBackupCode] saved the keys.
  Map<String, dynamic>? _pendingEnrolment;
  bool get deviceEnrolmentPending => _pendingEnrolment != null;

  /// Step 3: opens the root key with [code] on this device, checks it opens
  /// this account's key, saves the keys here and registers this device.
  /// The code never leaves the device; only its one-way lookup ID does.
  ///
  /// The keys are saved before the device is registered, so a network
  /// error then can't waste the code: [DeviceEnrolmentPending] means the
  /// details can be read already; call [finishDeviceEnrolment] to retry.
  Future<void> recoverWithBackupCode({
    required String recoveryToken,
    required String code,
  }) async {
    final uid = userId;
    if (uid == null) throw StateError('Not signed in.');
    if (CryptoService.normalizeBackupCode(code) == null) {
      throw const FormatException('Not a backup code');
    }
    final lookupId = await crypto.backupCodeLookupId(code, uid);
    final pkg = await api.post('/recovery/package', {
      'recovery_token': recoveryToken,
      'lookup_id': lookupId,
    }) as Map<String, dynamic>;

    final urkBytes = await crypto.unlockRootKeyWithBackupCode(
      code: code,
      userId: uid,
      ciphertext: pkg['wrapped_urk'] as String,
      nonce: pkg['nonce'] as String,
    );
    final urk = SecretKey(urkBytes);
    final encryptedPrivate = pkg['encrypted_account_private_key'] as String;
    final privateNonce = pkg['private_key_nonce'] as String;
    final accountPrivate = await crypto.decryptSecret(
      wrappingKey: urk,
      ciphertext: encryptedPrivate,
      nonce: privateNonce,
    );
    final accountKeyPair = await X25519().newKeyPairFromSeed(accountPrivate);
    final accountPublicKey = await accountKeyPair.extractPublicKey();

    // The opened key must be this account's key as the server lists it.
    final profile = await api.get('/crypto/profile') as Map<String, dynamic>;
    final listed = base64Decode(profile['account_public_key'] as String);
    if (!listEquals(accountPublicKey.bytes, listed) ||
        !listEquals(accountPublicKey.bytes,
            base64Decode(pkg['account_public_key'] as String))) {
      throw StateError("The backup code opened a key that isn't this "
          "account's. Nothing was changed.");
    }

    final deviceKeyPair = await crypto.generateKeyPair();
    final devicePublicKey = await deviceKeyPair.extractPublicKey();
    final devicePrivateBytes = await deviceKeyPair.extractPrivateKeyBytes();
    final deviceWrappedUrk = await crypto.wrapSecretForRecipient(
      secretBytes: urkBytes,
      recipientPublicKey: devicePublicKey,
    );

    await store.saveCryptoVersion(2);
    await store.saveDeviceWrappedUrk(
        deviceWrappedUrk.ciphertext, deviceWrappedUrk.nonce);
    await store.saveAccountPublicKey(base64Encode(accountPublicKey.bytes));
    await store.saveAccountEncryptedPrivateKey(encryptedPrivate);
    await store.saveAccountPrivateKeyNonce(privateNonce);
    await store.saveDevicePrivateKey(base64Encode(devicePrivateBytes));
    await store.saveDevicePublicKey(base64Encode(devicePublicKey.bytes));

    _userRootKey = urk;
    _accountKeyPair = accountKeyPair;
    _accountPublicKey = accountPublicKey;
    _deviceKeyPair = deviceKeyPair;
    _devicePublicKey = devicePublicKey;
    cryptoRecoveryRequired = false;

    _pendingEnrolment = {
      'device_id': _newId(),
      'device_name': _deviceName(),
      if (AppPlatform.isWeb) 'device_kind': 'browser-temporary',
      'device_public_key': base64Encode(devicePublicKey.bytes),
      'wrapped_urk': deviceWrappedUrk.ciphertext,
      'wrapped_urk_nonce': deviceWrappedUrk.nonce,
      'recovery_token': recoveryToken,
      'lookup_id': lookupId,
    };
    try {
      await finishDeviceEnrolment();
    } catch (e) {
      notifyListeners();
      throw DeviceEnrolmentPending(e);
    }
  }

  /// Registers this device after [recoverWithBackupCode], which uses up the
  /// backup code on the server, then loads everything with the new keys.
  Future<void> finishDeviceEnrolment() async {
    final body = _pendingEnrolment;
    if (body == null) return;
    final res =
        await api.post('/devices/enroll', body) as Map<String, dynamic>;
    await store.saveDeviceId(res['device_id'] as String);
    await _takeDeviceTokens(res);
    _pendingEnrolment = null;
    await _afterAuth();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Password checks and app lock (ADR-009)
  // ---------------------------------------------------------------------------

  PasswordChecks passwordChecks = const PasswordChecks();

  /// Locked: the keys and decrypted details are cleared from memory until
  /// the password is entered.
  bool locked = false;

  /// A hidden number was confirmed with the password; others show without
  /// asking again until the next lock.
  bool revealAllowed = false;

  DateTime? _wentAway;
  int _unlockFailures = 0;
  static const maxUnlockTries = 5;

  /// Offer the checks once, after the Emergency Kit is dealt with.
  bool get needsPasswordChecksOffer =>
      authenticated &&
      !locked &&
      !passwordChecks.offered &&
      !pendingEmergencyKit &&
      !needsEmergencyKit;

  Future<void> savePasswordChecks(PasswordChecks checks) async {
    passwordChecks = checks;
    await store.savePasswordChecks(checks.encode());
    notifyListeners();
  }

  /// Is [password] the signed-in user's password? Checked by the server.
  Future<bool> checkPassword(String password) async {
    try {
      await api.post('/auth/check-password', {'password': password});
      return true;
    } on ApiException catch (e) {
      if (e.statusCode == 403) return false;
      rethrow;
    }
  }

  /// Away from the app this long signs out (not only locks), whatever the
  /// lock settings say. The server ends app sign-ins after the same time
  /// without contact (TIJORI_PHONE_IDLE_MINUTES), so it doesn't rely on the
  /// app alone.
  static const idleSignOut = Duration(minutes: 15);

  /// Set when Tijori signed out after [idleSignOut] away; the sign-in screen
  /// says so.
  bool signedOutIdle = false;

  /// Tijori went to the background. Counted even when it's already locked
  /// (the screen turned off), so long absences still sign out.
  void appPaused(DateTime now) {
    // The web locks on idle time instead (webTick).
    if (AppPlatform.isWeb) return;
    if (!authenticated || OutsideApp.active) return;
    _wentAway ??= now;
  }

  /// Tijori is back: sign out after [idleSignOut] away, otherwise lock if it
  /// was away long enough.
  void appResumed(DateTime now) {
    final away = _wentAway;
    _wentAway = null;
    if (away == null || !authenticated) return;
    final gone = now.difference(away);
    if (gone >= idleSignOut) {
      unawaited(_signOutIdle());
    } else if (!locked && passwordChecks.locksAfter(gone)) {
      lock();
    }
  }

  Future<void> _signOutIdle() async {
    if (!authenticated || _expiring) return;
    _expiring = true;
    try {
      await logout(keepAlerts: true);
      signedOutIdle = true;
      notifyListeners();
    } finally {
      _expiring = false;
    }
  }

  /// While Tijori is open and in use, renews the sign-in now and then so
  /// the server's 15-minute limit only ends it after time away.
  Future<void> keepSignInAlive() async {
    if (AppPlatform.isWeb || !authenticated || locked || _wentAway != null) {
      return;
    }
    await api.renewNow();
  }

  /// The screen turned off or the phone/session locked.
  void screenTurnedOff() {
    if (authenticated && !locked && passwordChecks.lockOnOpen) lock();
  }

  /// Clears the keys and decrypted details from memory.
  void lock() {
    if (AppPlatform.isWeb && !webTrusted) {
      // A temporary browser keeps nothing to unlock with (ADR-008).
      unawaited(logout());
      return;
    }
    if (AppPlatform.isWeb) {
      // Its keys come back from the storage lock after the password.
      unawaited(store.wipeCryptoIdentity());
    }
    locked = true;
    revealAllowed = false;
    // Previews of files are decrypted content: drop them with the keys.
    FilePreviews.clear();
    _fieldCache.clear();
    _wentAway = null;
    _userRootKey = null;
    _accountKeyPair = null;
    _accountPublicKey = null;
    _deviceKeyPair = null;
    _devicePublicKey = null;
    _signingKeyPair = null;
    plan = FamilyPlan();
    activities = [];
    assignedToMe = [];
    flowRuns = [];
    instructions = {};
    checkins = {};
    contactDetails = {};
    _fileSenders.clear();
    notifyListeners();
  }

  /// No account key in memory (locked, or this device has none).
  @visibleForTesting
  bool get debugKeysInMemory =>
      _userRootKey != null || _accountKeyPair != null;

  /// Checks [password] with the server, then reopens the keys from this
  /// device's locked copy and reloads. Five wrong tries sign out.
  Future<UnlockResult> unlock(String password) async {
    try {
      if (!await checkPassword(password)) {
        if (++_unlockFailures >= maxUnlockTries) {
          await logout();
          return UnlockResult.signedOut;
        }
        return UnlockResult.wrong;
      }
      _unlockFailures = 0;
      final serverKey = await _bindDeviceStorageToUser();
      cryptoRecoveryRequired =
          !await _restoreLocalCryptoIdentity(expectedPublicKey: serverKey);
      locked = false;
      await _afterAuth();
      notifyListeners();
      return UnlockResult.unlocked;
    } on ApiException catch (e) {
      if (e.statusCode == 429) return UnlockResult.tooManyTries;
      if (e.statusCode == 401) {
        await logout();
        return UnlockResult.signedOut;
      }
      rethrow;
    } catch (_) {
      return UnlockResult.offline;
    }
  }

  // ---------------------------------------------------------------------------
  // Envelope v2: who may have written a value (ADR-005 F2)
  // ---------------------------------------------------------------------------

  /// A new random ID made on this phone, so values can be bound to their
  /// record, file or task before the server has seen it. Same form as the
  /// server's IDs: 32 lowercase hex characters.
  String _newId() => [
        for (final b in crypto.randomBytes(16))
          b.toRadixString(16).padLeft(2, '0'),
      ].join();

  /// People whose security key changed since this phone first saw it, by
  /// who ("user:<id>" / "email:<address>") → name. Their items are not shown
  /// and nothing is shared with them until this is checked.
  Map<String, String> changedKeys = {};

  /// The key the server gives for [who], remembered on first sight. Keys
  /// can't change on the server (ADR-005 F1), so a different one later is
  /// suspicious: returns null and records a warning.
  Future<SimplePublicKey?> _pinnedKey(String who, String keyB64,
      {String name = ''}) async {
    if (keyB64.isEmpty) return null;
    final seen = await store.readPinnedKey(who);
    if (seen == null) {
      await store.savePinnedKey(who, keyB64);
    } else if (seen != keyB64) {
      if (!changedKeys.containsKey(who)) {
        changedKeys = {...changedKeys, who: name};
        notifyListeners();
      }
      return null;
    }
    // Paused after a check that didn't match (ADR-007): not used until
    // they're confirmed again.
    if (changedKeys.containsKey(who)) return null;
    return SimplePublicKey(base64Decode(keyB64), type: KeyPairType.x25519);
  }

  StateError _keyChangedError(String who) => StateError(
      "$who's security key has changed. Tijori won't share with them until "
      'this is checked.');

  /// Keys allowed to have written a value in a record owned by
  /// [ownerUserId]: mine for my records, otherwise the owner's pinned key.
  Future<List<SimplePublicKey>> _ownerSenders(
      String ownerUserId, String ownerKeyB64,
      {String name = ''}) async {
    final own = _accountPublicKey;
    if (own == null) return const [];
    if (ownerUserId.isEmpty || ownerUserId == userId) return [own];
    final key = await _pinnedKey('user:$ownerUserId', ownerKeyB64, name: name);
    return key == null ? const [] : [key];
  }

  /// A task's content and evidence may be written by me, the record's owner
  /// or the person it's assigned to.
  Future<List<SimplePublicKey>> _activitySenders(
      Map<String, dynamic> json) async {
    final own = _accountPublicKey;
    if (own == null) return const [];
    final senders = [own];
    Future<void> add(Object? user, Object? key, Object? name) async {
      if (user is! String || user.isEmpty || user == userId) return;
      final k = await _pinnedKey('user:$user', (key ?? '') as String,
          name: (name ?? '') as String);
      if (k != null) senders.add(k);
    }

    await add(json['owner_user_id'], json['owner_public_key'],
        json['owner_name']);
    await add(json['assignee_user_id'], json['assignee_public_key'],
        json['assignee_name']);
    return senders;
  }

  // ---------------------------------------------------------------------------
  // Your devices (ADR-007 Part 1)
  // ---------------------------------------------------------------------------

  /// Set when the server said this device was removed; the sign-in screen
  /// explains what happened.
  bool deviceWasRemoved = false;
  bool _handlingRemoval = false;

  /// This device's ID for [email]'s account, if it has keys here.
  Future<String?> _deviceIdFor(String email) async {
    if (AppPlatform.isWeb) {
      // A trusted browser remembers its device (ADR-008).
      try {
        final uid = await browserKeys.account(email.trim());
        return uid == null ? null : await browserKeys.deviceId(uid);
      } catch (_) {
        return null;
      }
    }
    final uid = await store.readUserIdForEmail(email.trim());
    if (uid == null) return null;
    store.scopeToUser(uid);
    try {
      return await store.readDeviceId();
    } finally {
      store.scopeToUser(userId);
    }
  }

  /// New sign-in tokens tied to this device, from setup or enrolment.
  Future<void> _takeDeviceTokens(Map<String, dynamic> res) async {
    final access = (res['access_token'] ?? '') as String;
    final refresh = (res['refresh_token'] ?? '') as String;
    if (access.isEmpty) return;
    api.setToken(access);
    api.setRefreshToken(refresh);
    await store.saveTokens(access, refresh);
  }

  /// The server says this device was removed: delete its keys and sign out.
  /// Whose sign-in is under way, so a "this device was removed" answer to
  /// it deletes that account's keys on this device.
  String? _signingInEmail;

  /// The server says this device was removed: delete its keys and sign out.
  /// Also while signing in (the server refuses a removed device), so its old
  /// keys can never be opened again.
  Future<void> _onDeviceRemoved() async {
    if (_handlingRemoval) return;
    _handlingRemoval = true;
    try {
      api.setToken(null); // nothing more is sent as this device
      var uid = userId;
      final email = _signingInEmail;
      if (uid == null && email != null) {
        try {
          uid = AppPlatform.isWeb
              ? await browserKeys.account(email)
              : await store.readUserIdForEmail(email);
        } catch (_) {}
      }
      if (uid != null) {
        if (AppPlatform.isWeb) {
          try {
            await browserKeys.forget(uid); // the trusted browser's keys
          } catch (_) {}
        }
        store.scopeToUser(uid);
        await store.wipeCryptoIdentity();
      }
      if (authenticated) await logout();
      deviceWasRemoved = true;
      notifyListeners();
    } finally {
      _handlingRemoval = false;
    }
  }

  DateTime? _lastStillActiveCheck;

  /// Asks the server whether this device may still be used; a removed
  /// device is told so (and deletes its keys) without waiting for a click.
  /// Every 30 seconds on the web, and when the app comes back to the screen.
  Future<void> checkStillActive() async {
    if (!authenticated) return;
    final now = DateTime.now();
    final last = _lastStillActiveCheck;
    if (last != null && now.difference(last) < const Duration(seconds: 25)) {
      return;
    }
    _lastStillActiveCheck = now;
    try {
      await api.get('/auth/me');
    } catch (_) {
      // The API client acts on "device removed" / "password changed".
    }
  }

  void dismissDeviceRemoved() {
    deviceWasRemoved = false;
    notifyListeners();
  }

  Future<List<DeviceInfo>> loadDevices() async {
    final res = await api.get('/devices') as Map<String, dynamic>;
    return [
      for (final d in res['devices'] as List)
        DeviceInfo.fromJson(d as Map<String, dynamic>),
    ];
  }

  /// Signs the device out everywhere and deletes its copy of the keys on the
  /// server. Needs the password (checked by the server).
  Future<void> removeDevice(String deviceId, String password) async {
    await api.post('/devices/$deviceId/remove', {'password': password});
    await _signDeviceList(remove: {deviceId});
  }

  // ---------------------------------------------------------------------------
  // Signed device list (ADR-007 Part 2)
  // ---------------------------------------------------------------------------

  SimpleKeyPair? _signingKeyPair;
  SimplePublicKey? _signingPublicKey;

  /// The device list (or the signing key) couldn't be verified: no other
  /// device is treated as approved and a warning shows.
  bool deviceListUnverified = false;

  /// Opens the account signing key — or makes it, for accounts that don't
  /// have one yet — and signs this device into the list if it's missing.
  /// Any device holding the root key may do this; a device the server added
  /// on its own can't. Problems never block sign-in: they show as a warning.
  Future<void> _syncDeviceList() async {
    try {
      if (!await _openSigningKey()) return;
      final list = await _verifiedDeviceList();
      final id = await store.readDeviceId();
      final key = await store.readDevicePublicKey();
      if (list == null || id == null || key == null) return;
      if (list.approved[id] != key) {
        await _signDeviceList(add: {id: key});
      }
    } on ApiException {
      // Offline or an older server: try again next sign-in.
    }
  }

  Future<bool> _openSigningKey() async {
    final uid = userId;
    final urk = _userRootKey;
    if (uid == null || urk == null) return false;
    if (_signingKeyPair != null) return true;
    final profile = await api.get('/crypto/profile') as Map<String, dynamic>;
    final publicB64 = (profile['signing_public_key'] ?? '') as String;
    if (publicB64.isEmpty) {
      // First sign-in after the update, or a new account: make it here.
      final pair = await crypto.generateSigningKeyPair();
      final locked = await crypto.lockSigningKey(
          rootKey: urk, seed: await pair.extractPrivateKeyBytes(), userId: uid);
      final public = await pair.extractPublicKey();
      await api.put('/crypto/signing-key', {
        'public_key': base64Encode(public.bytes),
        'encrypted_private_key': locked.ciphertext,
        'nonce': locked.nonce,
      });
      _signingKeyPair = pair;
      _signingPublicKey = public;
      return true;
    }
    try {
      final seed = await crypto.unlockSigningKey(
        rootKey: urk,
        ciphertext: profile['encrypted_signing_private_key'] as String,
        nonce: profile['signing_private_key_nonce'] as String,
        userId: uid,
      );
      final pair = await crypto.signingKeyPairFromSeed(seed);
      final public = await pair.extractPublicKey();
      if (base64Encode(public.bytes) != publicB64) {
        throw const EnvelopeException('Signing key does not match');
      }
      _signingKeyPair = pair;
      _signingPublicKey = public;
      return true;
    } catch (_) {
      // Locked with another root key, or the listed key isn't its pair.
      deviceListUnverified = true;
      notifyListeners();
      return false;
    }
  }

  /// The list as last signed, checked here: right signature, this account,
  /// and not older than a version this phone has seen. Null (and a warning)
  /// if it fails.
  Future<DeviceApprovals?> _verifiedDeviceList() async {
    final signingKey = _signingPublicKey;
    if (signingKey == null) return null;
    final res = await api.get('/devices/signed-list') as Map<String, dynamic>;
    final version = (res['version'] ?? 0) as int;
    final seen = await store.readDeviceListVersion();
    if (version == 0 && seen == 0) {
      return const DeviceApprovals(verified: true);
    }
    final payload = (res['payload'] ?? '') as String;
    var ok = version >= seen &&
        await crypto.verifyDeviceList(
          payload: payload,
          signature: (res['signature'] ?? '') as String,
          signingPublicKey: signingKey,
        );
    final approved = <String, String>{};
    if (ok) {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      ok = data['user'] == userId && data['version'] == version;
      for (final d in data['devices'] as List) {
        approved[(d as Map)['id'] as String] = d['key'] as String;
      }
    }
    if (!ok) {
      deviceListUnverified = true;
      notifyListeners();
      return null;
    }
    if (version > seen) await store.saveDeviceListVersion(version);
    deviceListUnverified = false;
    return DeviceApprovals(verified: true, approved: approved);
  }

  /// Signs and uploads the next version of the list.
  Future<void> _signDeviceList({
    Map<String, String> add = const {},
    Set<String> remove = const {},
  }) async {
    final signingKey = _signingKeyPair;
    final uid = userId;
    if (signingKey == null || uid == null) return;
    final current = await _verifiedDeviceList();
    if (current == null) {
      throw StateError("Your device list couldn't be verified.");
    }
    final devices = {...current.approved, ...add}
      ..removeWhere((id, _) => remove.contains(id));
    final version = await store.readDeviceListVersion() + 1;
    final payload = CryptoService.deviceListPayload(
        userId: uid, version: version, devices: devices);
    await api.put('/devices/signed-list', {
      'version': version,
      'payload': payload,
      'signature': await crypto.signDeviceList(payload, signingKey),
    });
    await store.saveDeviceListVersion(version);
  }

  /// Which devices the user's own devices have approved.
  Future<DeviceApprovals> loadDeviceApprovals() async {
    if (!await _openSigningKey()) {
      return const DeviceApprovals(verified: false);
    }
    return await _verifiedDeviceList() ??
        const DeviceApprovals(verified: false);
  }

  /// Approves a device the server lists but the signed list doesn't
  /// (the screen asks for the password first).
  Future<void> approveDevice(DeviceInfo device) =>
      _signDeviceList(add: {device.id: device.publicKey});

  // ---------------------------------------------------------------------------
  // Linking a device (ADR-007 Part 3)
  // ---------------------------------------------------------------------------

  SimpleKeyPair? _linkDeviceKeyPair;
  LinkStart? _linkStart;

  /// On the new device: makes its device key and ID, opens a link session
  /// and returns what to show (QR code, typed code, 6 digits).
  Future<LinkStart> startLinking() async {
    final profile = await api.get('/crypto/profile') as Map<String, dynamic>;
    final signing = (profile['signing_public_key'] ?? '') as String;
    if (signing.isEmpty) {
      throw StateError('Open Tijori on your phone first so it can set up '
          'linking, then try again.');
    }
    final pair = await crypto.generateKeyPair();
    final publicKey = base64Encode((await pair.extractPublicKey()).bytes);
    final deviceId = _newId();
    final name = _deviceName();
    final res = await api.post('/devices/link-sessions', {
      'device_id': deviceId,
      'device_name': name,
      'device_public_key': publicKey,
      if (AppPlatform.isWeb) 'device_kind': 'browser-temporary',
    }) as Map<String, dynamic>;
    final sessionId = res['session_id'] as String;
    _linkDeviceKeyPair = pair;
    return _linkStart = LinkStart(
      sessionId: sessionId,
      deviceId: deviceId,
      typedCode: res['code'] as String,
      qrData: jsonEncode({
        't': 'tijori-link-v1',
        's': sessionId,
        'd': deviceId,
        'k': publicKey,
        'n': name,
      }),
      matchCode: await CryptoService.linkCode(
          sessionId: sessionId,
          devicePublicKey: publicKey,
          signingPublicKey: signing),
      expiresAt: DateTime.parse(res['expires_at'] as String),
    );
  }

  /// On the new device: true once the phone approved and this device has
  /// opened everything; false while waiting. Throws if the link expired.
  Future<bool> checkLinking() async {
    final start = _linkStart;
    final pair = _linkDeviceKeyPair;
    final uid = userId;
    if (start == null || pair == null || uid == null) {
      throw StateError('Start linking again.');
    }
    final res = await api.get('/devices/link-sessions/${start.sessionId}')
        as Map<String, dynamic>;
    final status = res['status'] as String;
    if (status == 'pending') return false;
    if (status != 'approved' || res['device_id'] != start.deviceId) {
      _linkStart = null;
      _linkDeviceKeyPair = null;
      throw StateError('This link has expired. Start again.');
    }

    // The root key must come from this account's key, for this session and
    // this device; then it must open this account's key.
    final profile = await api.get('/crypto/profile') as Map<String, dynamic>;
    final accountPublic = SimplePublicKey(
        base64Decode(profile['account_public_key'] as String),
        type: KeyPairType.x25519);
    final urkBytes = await crypto.decryptBytes(
      sealed: SealedBytes.fromJson(res['sealed'] as Map<String, dynamic>),
      context: SealContext.link(start.sessionId, start.deviceId),
      recipientKeyPair: pair,
      senders: [accountPublic],
    );
    final urk = SecretKey(urkBytes);
    final encryptedPrivate = profile['encrypted_account_private_key'] as String;
    final privateNonce = profile['private_key_nonce'] as String;
    final accountPair = await X25519().newKeyPairFromSeed(
        await crypto.decryptSecret(
            wrappingKey: urk, ciphertext: encryptedPrivate, nonce: privateNonce));
    final opened = await accountPair.extractPublicKey();
    if (!listEquals(opened.bytes, accountPublic.bytes)) {
      throw StateError("The key sent doesn't open this account. Nothing was "
          'changed.');
    }

    final devicePublic = await pair.extractPublicKey();
    final localCopy = await crypto.wrapSecretForRecipient(
        secretBytes: urkBytes, recipientPublicKey: devicePublic);
    await store.saveCryptoVersion(2);
    await store.saveDeviceWrappedUrk(localCopy.ciphertext, localCopy.nonce);
    await store.saveAccountPublicKey(base64Encode(opened.bytes));
    await store.saveAccountEncryptedPrivateKey(encryptedPrivate);
    await store.saveAccountPrivateKeyNonce(privateNonce);
    await store.saveDevicePrivateKey(
        base64Encode(await pair.extractPrivateKeyBytes()));
    await store.saveDevicePublicKey(base64Encode(devicePublic.bytes));
    await store.saveDeviceId(start.deviceId);
    await _takeDeviceTokens(res);

    _userRootKey = urk;
    _accountKeyPair = accountPair;
    _accountPublicKey = opened;
    _deviceKeyPair = pair;
    _devicePublicKey = devicePublic;
    cryptoRecoveryRequired = false;
    _linkStart = null;
    _linkDeviceKeyPair = null;
    await _afterAuth();
    notifyListeners();
    return true;
  }

  /// On the trusted phone: what a scanned QR code or a typed code asks for,
  /// with the 6 digits this phone computes itself.
  Future<LinkRequest> readLinkRequest({String? qr, String? typedCode}) async {
    if (!await _openSigningKey() || _signingPublicKey == null) {
      throw StateError("Tijori couldn't verify your account's signing key.");
    }
    final Map<String, dynamic> data;
    if (qr != null) {
      final raw = jsonDecode(qr);
      if (raw is! Map || raw['t'] != 'tijori-link-v1') {
        throw const FormatException("That isn't a Tijori link code.");
      }
      data = {
        'session_id': raw['s'],
        'device_id': raw['d'],
        'device_public_key': raw['k'],
        'device_name': raw['n'] ?? '',
      };
    } else {
      data = await api.get('/devices/link-sessions/lookup?code='
          '${Uri.encodeQueryComponent(typedCode ?? '')}') as Map<String, dynamic>;
    }
    final sessionId = data['session_id'] as String;
    final publicKey = data['device_public_key'] as String;
    return LinkRequest(
      sessionId: sessionId,
      deviceId: data['device_id'] as String,
      deviceName: (data['device_name'] ?? '') as String,
      devicePublicKey: publicKey,
      matchCode: await CryptoService.linkCode(
        sessionId: sessionId,
        devicePublicKey: publicKey,
        signingPublicKey: base64Encode(_signingPublicKey!.bytes),
      ),
    );
  }

  /// On the trusted phone, after the user confirmed the 6 digits match:
  /// sends the root key sealed for the new device and signs it into the
  /// device list.
  // ---------------------------------------------------------------------------
  // Confirming family members (ADR-007 Part 4)
  // ---------------------------------------------------------------------------

  /// People this phone confirmed, by their account ID.
  Map<String, PersonConfirmation> confirmations = {};

  Future<void> _loadConfirmations() async {
    final found = <String, PersonConfirmation>{};
    for (final c in contacts) {
      if (c.userId.isEmpty || c.userId == userId) continue;
      // Remembers their key on first sight; a later change pauses them.
      await _pinnedKey('user:${c.userId}', c.accountPublicKey,
          name: c.displayName);
      final conf =
          PersonConfirmation.decode(await store.readConfirmation(c.userId));
      if (conf != null) found[c.userId] = conf;
      if (await store.readConfirmPaused(c.userId)) {
        changedKeys = {...changedKeys, 'user:${c.userId}': c.displayName};
      }
    }
    confirmations = found;
  }

  ConfirmState confirmStateOf(ContactItem c) {
    if (c.userId.isEmpty || c.accountPublicKey.isEmpty) {
      return ConfirmState.notOnTijori;
    }
    if (changedKeys.containsKey('user:${c.userId}')) return ConfirmState.paused;
    final conf = confirmations[c.userId];
    return conf != null && conf.key == c.accountPublicKey
        ? ConfirmState.confirmed
        : ConfirmState.notConfirmed;
  }

  /// Family members on Tijori, and how many of them are confirmed.
  (int, int) get familyConfirmed {
    final family = [
      for (final c in contacts)
        if (c.isFamily && c.userId.isNotEmpty && c.userId != userId) c,
    ];
    final done = family
        .where((c) => confirmStateOf(c) == ConfirmState.confirmed)
        .length;
    return (done, family.length);
  }

  String get _myAccountKey => base64Encode(_accountPublicKey!.bytes);

  /// What this phone's QR code carries for [c] to scan: my key from this
  /// phone, and the key my phone has for them.
  String confirmQrFor(ContactItem c) => jsonEncode({
        't': 'tijori-confirm-v1',
        'u': userId,
        'k': _myAccountKey,
        'p': c.accountPublicKey,
      });

  /// Checks [c]'s scanned QR code: their key, straight from their phone,
  /// must be the one the server gives me, and their phone must have my
  /// real key. True (and confirmed) if both match.
  Future<bool> checkConfirmQr(ContactItem c, String raw) async {
    Object? data;
    try {
      data = jsonDecode(raw);
    } catch (_) {
      data = null;
    }
    if (data is! Map ||
        data['t'] != 'tijori-confirm-v1' ||
        data['u'] != c.userId) {
      // Not their code (another person's, or not Tijori's): try again.
      throw const FormatException("That isn't their Tijori confirm code.");
    }
    final ok = data['k'] == c.accountPublicKey && data['p'] == _myAccountKey;
    if (ok) {
      await markConfirmed(c, how: 'in person');
    } else {
      await markNotMatching(c);
    }
    return ok;
  }

  /// The 4 pictures to read aloud with [c] on a call.
  Future<List<ConfirmPicture>> confirmPicturesWith(ContactItem c) async => [
        for (final i in await CryptoService.confirmPictureIndexes(
            _myAccountKey, c.accountPublicKey))
          confirmPictures[i],
      ];

  /// [c]'s current key is really theirs: use it from now on, clear any
  /// key-change warning for them, and show the badge.
  Future<void> markConfirmed(ContactItem c, {required String how}) async {
    final who = 'user:${c.userId}';
    await store.savePinnedKey(who, c.accountPublicKey);
    final conf = PersonConfirmation(
        key: c.accountPublicKey, at: DateTime.now(), how: how);
    await store.saveConfirmation(c.userId, conf.encode());
    await store.setConfirmPaused(c.userId, false);
    confirmations = {...confirmations, c.userId: conf};
    changedKeys = {...changedKeys}..remove(who);
    notifyListeners();
  }

  /// The check didn't match: sharing with [c] pauses until it does.
  Future<void> markNotMatching(ContactItem c) async {
    await store.setConfirmPaused(c.userId, true);
    changedKeys = {...changedKeys, 'user:${c.userId}': c.displayName};
    notifyListeners();
  }

  /// Sends [c] a push asking them to open Tijori to confirm together.
  Future<void> requestConfirmation(ContactItem c) async {
    await api.post(
        '/families/${activeFamily!.id}/contacts/${c.id}/confirm-request');
  }

  /// The person with [email], if they're on Tijori and should be asked
  /// about before the first share (asked once per person).
  Future<ContactItem?> askBeforeSharingWith(String email) async {
    final c = contacts
        .where((c) => c.email.toLowerCase() == email.trim().toLowerCase())
        .firstOrNull;
    if (c == null || confirmStateOf(c) != ConfirmState.notConfirmed) {
      return null;
    }
    if (await store.askedBeforeSharing(c.userId)) return null;
    await store.markAskedBeforeSharing(c.userId);
    return c;
  }

  Future<void> approveLink(LinkRequest request) async {
    final urk = _userRootKey;
    final account = _accountKeyPair;
    if (urk == null || account == null) {
      throw StateError("This device doesn't hold your encryption keys.");
    }
    final sealed = await crypto.encryptBytes(
      data: await urk.extractBytes(),
      context: SealContext.link(request.sessionId, request.deviceId),
      recipientPublicKey: SimplePublicKey(
          base64Decode(request.devicePublicKey),
          type: KeyPairType.x25519),
      senderKeyPair: account,
    );
    await api.post('/devices/link-sessions/${request.sessionId}/approve',
        {'sealed': sealed.toJson()});
    await _signDeviceList(add: {request.deviceId: request.devicePublicKey});
  }

  // ---------------------------------------------------------------------------
  // The browser (ADR-008 Part 2)
  // ---------------------------------------------------------------------------

  BrowserKeys? _browserKeys;
  BrowserKeys get browserKeys => _browserKeys ??= BrowserKeys();

  @visibleForTesting
  set debugBrowserKeys(BrowserKeys keys) => _browserKeys = keys;

  /// This browser keeps the root key under its storage lock ("Trust this
  /// browser"). Otherwise it's temporary: nothing kept, gone with the tab.
  bool webTrusted = false;

  /// The web sign-in ends 12 hours after it starts, and locks after 10
  /// minutes without use (ADR-008).
  static const webIdleLock = Duration(minutes: 10);
  static const webSessionLength = Duration(hours: 12);
  DateTime? webSignedInAt;
  DateTime webLastActivity = DateTime.now();

  /// Set when the 12 hours ran out; the sign-in screen says so.
  bool webSessionEnded = false;

  /// A trusted browser: opens the saved root key and this account's key.
  Future<bool> _restoreBrowserKeys({String? expectedPublicKey}) async {
    final uid = userId;
    if (uid == null) return false;
    try {
      final urkBytes = await browserKeys.open(uid);
      if (urkBytes == null) return false;
      final profile = await api.get('/crypto/profile') as Map<String, dynamic>;
      final accountPublic =
          base64Decode(profile['account_public_key'] as String);
      final urk = SecretKey(urkBytes);
      final pair = await X25519().newKeyPairFromSeed(await crypto.decryptSecret(
        wrappingKey: urk,
        ciphertext: profile['encrypted_account_private_key'] as String,
        nonce: profile['private_key_nonce'] as String,
      ));
      final opened = await pair.extractPublicKey();
      if (!listEquals(opened.bytes, accountPublic) ||
          (expectedPublicKey != null &&
              !listEquals(opened.bytes, base64Decode(expectedPublicKey)))) {
        return false;
      }
      final deviceId = await browserKeys.deviceId(uid);
      if (deviceId != null) await store.saveDeviceId(deviceId);
      _userRootKey = urk;
      _accountKeyPair = pair;
      _accountPublicKey = opened;
      webTrusted = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// "Trust this browser": keeps the root key here under the storage lock,
  /// and tells Tijori it's no longer temporary.
  Future<void> trustThisBrowser() async {
    final uid = userId;
    final urk = _userRootKey;
    final deviceId = await store.readDeviceId();
    if (uid == null || urk == null || deviceId == null) {
      throw StateError('This browser has no keys to keep.');
    }
    await api.post('/devices/$deviceId/trust');
    await browserKeys.save(uid, await urk.extractBytes(), deviceId);
    webTrusted = true;
    notifyListeners();
  }

  /// The person is using the page (pointer or keys).
  void webActivity(DateTime now) => webLastActivity = now;

  /// Checked every so often: lock after 10 minutes idle, sign out after 12
  /// hours.
  void webTick(DateTime now) {
    if (!AppPlatform.isWeb || !authenticated) return;
    unawaited(checkStillActive());
    final since = webSignedInAt;
    if (since != null && now.difference(since) >= webSessionLength) {
      unawaited(_endWebSession());
      return;
    }
    if (!locked && now.difference(webLastActivity) >= webIdleLock) lock();
  }

  Future<void> _endWebSession() async {
    if (!authenticated) return;
    await logout();
    webSessionEnded = true;
    notifyListeners();
  }

  /// The password was reset elsewhere: sign out here. The keys on this
  /// device stay, so signing in with the new password opens everything.
  bool passwordChangedElsewhere = false;

  Future<void> _onPasswordChanged() async {
    if (!authenticated) return;
    await logout();
    passwordChangedElsewhere = true;
    notifyListeners();
  }

  /// The sign-in could not be renewed (15 minutes without contact, or
  /// refused): signed
  /// out here. The keys on this device stay, so signing in again opens
  /// everything without a backup code.
  bool sessionExpired = false;
  bool _expiring = false;

  Future<void> _onSessionExpired() async {
    if (!authenticated || _expiring) return;
    _expiring = true;
    try {
      // Mostly the server's 15-minute limit: an automatic sign-out, so the
      // reminders and notifications stay (see logout).
      await logout(keepAlerts: true);
      sessionExpired = true;
      notifyListeners();
    } finally {
      _expiring = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Forgot password: a code by email (and SMS while it's on)
  // ---------------------------------------------------------------------------

  /// Sends the reset code(s). The answer is the same whether or not the
  /// email has an account.
  Future<PasswordResetStart> startPasswordReset(String email) async {
    final res = await api.post('/auth/password-reset/start', {
      'email': email.trim(),
    }) as Map<String, dynamic>;
    return PasswordResetStart(
      resetId: res['reset_id'] as String,
      needsSms: res['needs_sms'] as bool? ?? false,
      resendAfterSeconds: res['resend_after_seconds'] as int? ?? 30,
    );
  }

  /// Sets the new password, then signs in with it on this device.
  Future<void> completePasswordReset({
    required String email,
    required PasswordResetStart started,
    required String emailCode,
    String? mobileCode,
    required String newPassword,
  }) async {
    await api.post('/auth/password-reset/complete', {
      'reset_id': started.resetId,
      'email_code': emailCode.trim(),
      if (mobileCode != null && mobileCode.trim().isNotEmpty)
        'mobile_code': mobileCode.trim(),
      'new_password': newPassword,
    });
    passwordChangedElsewhere = false;
    await login(email: email.trim(), password: newPassword);
  }

  Future<void> deleteActivity(ActivityItem item) async {
    await api.delete('/activities/${item.id}');
    activities = activities.where((a) => a.id != item.id).toList();
    notifyListeners();
    await syncReminders();
  }

  // ---------------------------------------------------------------------------
  // Family workflow (ADR-001): instructions, steps, assignment, evidence
  // ---------------------------------------------------------------------------

  /// Tasks on other people's records that were assigned to me.
  List<ActivityItem> assignedToMe = [];

  /// Instructions on my records in the active family, by record id.
  Map<String, RecordInstruction> instructions = {};

  /// Today's check-in answer ("covered" | "check"), if given.
  Map<String, String> checkins = {};

  Future<void> loadWorkflow({bool notify = true}) async {
    if (activeFamily == null) return;
    try {
      final assigned = await api.get('/activities/assigned') as List;
      assignedToMe = [
        for (final a in assigned)
          await _activityFromJson(a as Map<String, dynamic>),
      ];
    } on ApiException {
      assignedToMe = [];
    }
    try {
      final res =
          await api.get('/families/${activeFamily!.id}/instructions') as List;
      instructions = {
        for (final j in res)
          (j as Map<String, dynamic>)['record_id'] as String:
              await _instructionFromJson(j),
      };
    } on ApiException {
      instructions = {};
    }
    try {
      final since = _isoDate(DateTime.now().subtract(const Duration(days: 7)));
      final res = await api
          .get('/families/${activeFamily!.id}/checkins?since=$since') as List;
      checkins = {
        for (final c in res)
          (c as Map<String, dynamic>)['day'] as String: c['answer'] as String,
      };
    } on ApiException {
      checkins = {};
    }
    if (notify) notifyListeners();
  }

  Future<RecordInstruction> _instructionFromJson(Map<String, dynamic> j) async {
    final opened = await _openSealed(j['content'],
        context: SealContext.instruction(j['record_id'] as String));
    final review = j['review_on'] as String?;
    return RecordInstruction(
      id: j['id'] as String,
      recordId: j['record_id'] as String,
      instruction: (opened['instruction'] ?? '') as String,
      why: (opened['why'] ?? '') as String,
      precaution: (opened['precaution'] ?? '') as String,
      decision: (opened['decision'] ?? instructionDecisions.first) as String,
      reviewOn: review == null ? null : DateTime.tryParse(review),
      readable: opened.isNotEmpty,
    );
  }

  Future<RecordInstruction> saveInstruction({
    required String recordId,
    required String instruction,
    String why = '',
    String precaution = '',
    String decision = 'Recorded family direction',
    DateTime? reviewOn,
  }) async {
    final res = await api.put('/records/$recordId/instruction', {
      'content': await _sealJson(context: SealContext.instruction(recordId), {
        'instruction': instruction.trim(),
        'why': why.trim(),
        'precaution': precaution.trim(),
        'decision': decision,
      }),
      if (reviewOn != null) 'review_on': _isoDate(reviewOn),
    });
    final ins = await _instructionFromJson(res as Map<String, dynamic>);
    instructions = {...instructions, recordId: ins};
    notifyListeners();
    return ins;
  }

  Future<void> deleteInstruction(String recordId) async {
    await api.delete('/records/$recordId/instruction');
    instructions = {...instructions}..remove(recordId);
    await loadActivities();
  }

  /// A step of [recordId]'s instruction.
  Future<ActivityItem> addStep({
    required String recordId,
    required String title,
    String notes = '',
    DateTime? due,
    String priority = 'Medium',
    List<String> requires = const [],
    String? helperContactId,
  }) async {
    final ins = instructions[recordId];
    final order = activities
        .where((a) => a.recordId == recordId && a.instructionId != null)
        .length;
    final id = _newId();
    final res = await api.post('/records/$recordId/activities', {
      'id': id,
      'kind': 'Task',
      'priority': priority,
      if (due != null) 'due': _isoDate(due),
      'content': await _sealActivity(recordId, id, title.trim(), notes.trim()),
      if (ins != null) 'instruction_id': ins.id,
      'step_order': order,
      'requires': requires,
      if (helperContactId != null) 'helper_contact_id': helperContactId,
    });
    final item = await _activityFromJson(res as Map<String, dynamic>);
    activities = [...activities, item];
    notifyListeners();
    await syncReminders();
    return item;
  }

  Future<ActivityItem> _patchWorkflow(
      ActivityItem item, Map<String, dynamic> body) async {
    final res = await api.patch('/activities/${item.id}', body);
    final updated = await _activityFromJson(res as Map<String, dynamic>);
    if (updated.mine) {
      activities = [
        for (final a in activities) a.id == item.id ? updated : a,
      ];
    } else {
      assignedToMe = [
        for (final a in assignedToMe) a.id == item.id ? updated : a,
      ];
    }
    notifyListeners();
    await syncReminders();
    return updated;
  }

  /// Moves the task to [stage]. The server enforces the gates (evidence
  /// before review, reviewed categories before approval, owner approves).
  Future<ActivityItem> setStage(ActivityItem item, String stage) =>
      _patchWorkflow(item, {'stage': stage});

  Future<ActivityItem> setReviewed(ActivityItem item, List<String> reviewed) =>
      _patchWorkflow(item, {'reviewed': reviewed});

  Future<ActivityItem> setRequires(ActivityItem item, List<String> requires) =>
      _patchWorkflow(item, {'requires': requires});

  Future<ActivityItem> setHelper(ActivityItem item, String? contactId) =>
      _patchWorkflow(item, {
        if (contactId == null) 'clear_helper': true,
        if (contactId != null) 'helper_contact_id': contactId,
      });

  /// Seals the evidence note once and wraps its key for the record owner
  /// and the assignee, so both can read it.
  Future<ActivityItem> saveEvidence(ActivityItem item, String note) async {
    final (keyPair, publicKey) = _identity();
    final context = SealContext.activity(item.recordId, item.id, 'evidence');
    final sealed = await crypto.encryptBytes(
      data: utf8.encode(jsonEncode({'note': note.trim()})),
      context: context,
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    final me = userId ?? '';
    final wraps = <String, String>{me: sealed.wrappedDek};
    Future<void> wrapFor(String? user, String publicKeyB64) async {
      if (user == null || user.isEmpty || user == me || publicKeyB64.isEmpty) {
        return;
      }
      final theirs = await _pinnedKey('user:$user', publicKeyB64);
      if (theirs == null) throw _keyChangedError(user);
      wraps[user] = await crypto.rewrapDekForRecipient(
        wrappedDek: sealed.wrappedDek,
        context: context,
        ownKeyPair: keyPair,
        recipientPublicKey: theirs,
      );
    }

    await wrapFor(item.ownerUserId, item.ownerPublicKey);
    await wrapFor(item.assigneeUserId, item.assigneePublicKey);
    return _patchWorkflow(item, {
      'evidence': {
        'ciphertext': sealed.ciphertext,
        'nonce': sealed.nonce,
        'wraps': wraps,
      },
    });
  }

  /// Assigns [item] to one of the family's people (by email), re-wrapping
  /// the task's keys for them on this device. null unassigns.
  Future<ActivityItem> assignTask(ActivityItem item, String? email) async {
    if (email == null) {
      final res = await api.put('/activities/${item.id}/assignee', {'email': null});
      return _replaceActivity(res as Map<String, dynamic>);
    }
    final (keyPair, _) = _identity();
    final found = await api.post('/activities/${item.id}/assignee-lookup', {
      'email': email.trim(),
    }) as Map<String, dynamic>;
    final foundEmail = found['email'] as String;
    final theirs = await _pinnedKey(
        'email:${foundEmail.toLowerCase()}', found['public_key'] as String,
        name: foundEmail);
    if (theirs == null) throw _keyChangedError(foundEmail);
    Future<String?> rewrap(String wrapped, String part) async =>
        wrapped.isEmpty
            ? null
            : crypto.rewrapDekForRecipient(
                wrappedDek: wrapped,
                context: SealContext.activity(item.recordId, item.id, part),
                ownKeyPair: keyPair,
                recipientPublicKey: theirs,
              );
    final res = await api.put('/activities/${item.id}/assignee', {
      'email': foundEmail,
      'content_wrapped_dek': await rewrap(item.contentWrappedDek, 'content'),
      if (item.evidenceWrappedDek.isNotEmpty)
        'evidence_wrapped_dek':
            await rewrap(item.evidenceWrappedDek, 'evidence'),
    });
    return _replaceActivity(res as Map<String, dynamic>);
  }

  Future<ActivityItem> _replaceActivity(Map<String, dynamic> json) async {
    final updated = await _activityFromJson(json);
    activities = [
      for (final a in activities) a.id == updated.id ? updated : a,
    ];
    notifyListeners();
    return updated;
  }

  /// Today's family check-in. "check" adds a follow-up task due in a week.
  Future<void> answerCheckin({
    required String answer,
    required String categoryId,
    String? recordId,
    String question = '',
  }) async {
    if (activeFamily == null) return;
    final today = _isoDate(DateTime.now());
    String? taskId;
    if (answer == 'check' && recordId != null) {
      final task = await createActivity(
        recordId: recordId,
        kind: 'Task',
        title: 'Check: $question',
        priority: 'High',
        due: DateTime.now().add(const Duration(days: 7)),
      );
      taskId = task.id;
    }
    await api.post('/families/${activeFamily!.id}/checkins', {
      'day': today,
      'category_id': categoryId,
      'answer': answer,
      if (taskId != null) 'activity_id': taskId,
    });
    checkins = {...checkins, today: answer};
    notifyListeners();
  }

  /// Contact details (phone, notes, fee, days), decrypted, by contact id.
  Map<String, ContactDetails> contactDetails = {};

  Future<void> saveContactDetails(String contactId, ContactDetails d) async {
    if (activeFamily == null) return;
    final res = await api.put(
      '/families/${activeFamily!.id}/contacts/$contactId/details',
      {
        'details': d.isEmpty
            ? null
            : await _sealJson(d.toJson(),
                context: SealContext.contactDetails(contactId)),
      },
    );
    final updated = ContactItem.fromJson(res as Map<String, dynamic>);
    contacts = [for (final c in contacts) c.id == contactId ? updated : c];
    contactDetails = {...contactDetails, contactId: d};
    notifyListeners();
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

  /// Opens a sealed JSON value bound to [context]. [senders] defaults to
  /// this account only.
  Future<Map<String, dynamic>> _openSealed(
    Object? content, {
    required String context,
    List<SimplePublicKey>? senders,
  }) async {
    if (content is! Map<String, dynamic> ||
        _accountKeyPair == null ||
        _accountPublicKey == null) {
      return {};
    }
    try {
      final clear = await crypto.decryptBytes(
        sealed: SealedBytes.fromJson(content),
        context: context,
        recipientKeyPair: _accountKeyPair!,
        senders: senders ?? [_accountPublicKey!],
      );
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>> _sealJson(
    Map<String, dynamic> payload, {
    required String context,
  }) async {
    final (keyPair, publicKey) = _identity();
    final sealed = await crypto.encryptBytes(
      data: utf8.encode(jsonEncode(payload)),
      context: context,
      recipientPublicKey: publicKey,
      senderKeyPair: keyPair,
    );
    return sealed.toJson();
  }

  Future<FlowStepState> _flowStepFromJson(
      String flowId, Map<String, dynamic> s) async {
    final opened = await _openSealed(s['content'],
        context: SealContext.flowStep(flowId, s['index'] as int));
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
    final flowId = j['id'] as String;
    final authority = await _openSealed(j['authority_content'],
        context: SealContext.flowAuthority(flowId));
    return FlowRunItem(
      id: j['id'] as String,
      recordId: j['record_id'] as String,
      variant: j['variant'] as String,
      title: j['title'] as String,
      authority: j['authority'] as bool,
      authorityNote: (authority['note'] ?? '') as String,
      steps: [
        for (final s in j['steps'] as List)
          await _flowStepFromJson(flowId, s as Map<String, dynamic>),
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
      'content': await _sealJson({'note': note.trim()},
          context: SealContext.flowAuthority(run.id)),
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
      }, context: SealContext.flowStep(run.id, index)),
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
      await _loadConfirmations();
      contactDetails = {
        for (final c in res)
          if ((c as Map<String, dynamic>)['details'] != null)
            c['id'] as String:
                ContactDetails.fromJson(await _openSealed(c['details'],
                    context: SealContext.contactDetails(c['id'] as String))),
      };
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

  /// Whether to offer sharing with the family right after a record is
  /// added ("Don't ask me again" turns it off; Account turns it back on).
  Future<bool> askShareAfterAdd() => store.readAskShareAfterAdd();

  Future<void> setAskShareAfterAdd(bool ask) =>
      store.saveAskShareAfterAdd(ask);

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
  ///
  /// [files]: the attached files they can see, their keys re-wrapped here
  /// too (ADR-013). null leaves an existing share's files as they are.
  Future<ShareGrantItem> shareRecord({
    required Record record,
    required String email,
    required List<String> fieldKeys,
    DateTime? expiresAt,
    String purpose = '',
    List<AttachmentItem>? files,
  }) async {
    final (keyPair, _) = _identity();
    final found = await api.post('/records/${record.id}/share-recipient', {
      'email': email.trim(),
    }) as Map<String, dynamic>;
    final recipientEmail = found['email'] as String;
    final recipientKey = await _pinnedKey(
        'user:${found['user_id']}', found['public_key'] as String,
        name: recipientEmail);
    if (recipientKey == null) throw _keyChangedError(recipientEmail);

    // Use the latest copy so newly added fields are included.
    final current = Record.fromJson(
      await api.get('/records/${record.id}') as Map<String, dynamic>,
    );
    final wrapped = <String, String>{};
    for (final f in current.fields) {
      if (!fieldKeys.contains(f.fieldKey) || f.wrappedDek.isEmpty) continue;
      wrapped[f.fieldKey] = await crypto.rewrapDekForRecipient(
        wrappedDek: f.wrappedDek,
        context: SealContext.field(record.id, f.fieldKey),
        ownKeyPair: keyPair,
        recipientPublicKey: recipientKey,
      );
    }

    final fileWraps = <String, Map<String, String>>{
      for (final f in files ?? const <AttachmentItem>[])
        f.id: await _wrapFileFor(f, keyPair, recipientKey),
    };

    final res = await api.post('/shares', {
      'record_id': record.id,
      'recipient_email': recipientEmail,
      'field_scope': fieldKeys,
      'recipient_wrapped_deks': wrapped,
      if (expiresAt != null) 'expires_at': _isoDate(expiresAt),
      if (purpose.isNotEmpty) 'purpose': purpose,
      // The share notice shown before sharing (ADR-015).
      'notice_version': shareReviewNoticeVersion,
      if (files != null) ...{
        'attachment_scope': [for (final f in files) f.id],
        'recipient_attachment_wraps': fileWraps,
      },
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
  ///
  /// With a renewing Google Play plan, this phone's purchase tokens go with
  /// the request so the server cancels the subscription first (ADR-018
  /// decision 11). If that fails the server deletes nothing and answers
  /// 409; [skipPlayCancel] is "Delete anyway".
  Future<void> deleteAccount(String password,
      {bool skipPlayCancel = false}) async {
    final plan = accountPlan;
    final tokens = !skipPlayCancel &&
            billing != null &&
            !billing!.isApple &&
            plan != null &&
            plan.isPlay &&
            plan.autoRenewing != false
        ? await billing!.tokensForDeletion()
        : const <String>[];
    await api.post('/me/delete-account', {
      'password': password,
      'confirm': 'DELETE',
      if (tokens.isNotEmpty) 'play_tokens': tokens,
      if (skipPlayCancel) 'skip_play_cancel': true,
    });
    await reminders.cancelAll().catchError((_) {});
    await store.deleteFamilyPlans().catchError((_) {});
    await store.wipeCryptoIdentity(); // scoped to this account
    await store.clearSession();
    authenticated = false;
    userId = null;
    displayName = '';
    email = '';
    families = [];
    activities = [];
    flowRuns = [];
    contacts = [];
    contactDetails = {};
    _fileSenders.clear();
    assignedToMe = [];
    instructions = {};
    checkins = {};
    familyLinks = [];
    await logout();
  }

  // ---------------------------------------------------------------------------
  // Tijori ID + vendor inbox
  // ---------------------------------------------------------------------------

  /// The user's permanent Tijori ID (ADR-022). The server creates it when
  /// encryption is set up; the user can only pause partner requests.
  Future<TijoriIdInfo> loadTijoriId() async {
    final res = await api.get('/me/tijori-id') as Map<String, dynamic>;
    return TijoriIdInfo.fromJson(res);
  }

  /// Pause or resume partner requests. The ID itself never changes.
  Future<TijoriIdInfo> setTijoriIdPaused(bool paused) async {
    final res = await api.put('/me/tijori-id/pause', {'paused': paused})
        as Map<String, dynamic>;
    return TijoriIdInfo.fromJson(res);
  }

  Future<List<InboxItem>> loadInbox() async {
    final res = await api.get('/inbox') as List;
    return res
        .map((i) => InboxItem.fromJson(i as Map<String, dynamic>))
        .toList();
  }

  /// Saves a delivery as a record: in [familyId] (default: the active
  /// family) and [categoryId] (default: the partner's choice; only the
  /// partner's allowed categories are accepted by the server). The vendor's
  /// values and files are opened here and saved as this account's own
  /// (envelope v2, ADR-005 F2, ADR-017); the server only closes the delivery
  /// and never copies the vendor's ciphertext. If a file can't be saved, the
  /// new record is removed again and the delivery stays waiting.
  ///
  /// A file the partner sent in chunks (ADR-023 Addendum B) is opened and
  /// re-sealed one chunk at a time under the record with a new key, so the
  /// whole file is never in memory. Throws [DeliveryNoRoom] before anything
  /// is created when the files don't fit in the plan.
  ///
  /// [onFileProgress] hears how far each chunked file has got (0–1) and
  /// [onRetry] when a piece is tried again, for the progress panel.
  Future<Record> acceptDelivery(InboxItem item,
      {String? categoryId,
      String? familyId,
      void Function(DeliveryFile file, double done)? onFileProgress,
      void Function(int seconds)? onRetry}) async {
    final family = familyId ?? activeFamily?.id;
    if (family == null) {
      throw StateError('No active family');
    }
    await _checkRoomForDelivery(item, family);
    final values = await openDeliveryFields(item.fields, deliveryId: item.id);
    final record = await createRecord(
      categoryId: categoryId ?? item.category,
      subtype: item.subtype,
      title: item.title.isEmpty ? item.partnerName : item.title,
      fieldValues: {
        for (final e in values.entries)
          if (e.value != unreadableValue) e.key: e.value,
      },
      familyId: family,
    );
    try {
      for (final file in item.files) {
        if (file.isStream && file.sizeBytes > attachmentMaxBytes) {
          await uploadStreamAttachment(
            recordId: record.id,
            size: file.sizeBytes,
            open: () => _deliveryPieces(item, file, onRetry: onRetry),
            fileName: await openDeliveryFileName(item, file),
            mimeType: file.mimeType,
            kind: file.kind,
            onProgress: onFileProgress == null
                ? null
                : (done) => onFileProgress(file, done),
            onRetry: onRetry,
          );
          continue;
        }
        final bytes = await downloadDeliveryFile(item, file);
        await uploadAttachment(
          recordId: record.id,
          bytes: bytes,
          fileName: await openDeliveryFileName(item, file),
          mimeType: file.mimeType,
          kind: file.kind,
        );
      }
      await api.post('/inbox/${item.id}/accept', {
        'family_id': family,
        'record_id': record.id,
      });
    } catch (_) {
      try {
        await deleteRecord(record);
      } catch (e) {
        debugPrint('Removing a half-saved delivery failed: $e');
      }
      rethrow;
    }
    return record;
  }

  Future<void> rejectDelivery(String deliveryId) async {
    await api.post('/inbox/$deliveryId/reject');
  }

  /// A delivered file's name, opened on this device ("Document" if it
  /// can't be).
  Future<String> openDeliveryFileName(InboxItem item, DeliveryFile file) async {
    final (keyPair, _) = _identity();
    try {
      return utf8.decode(await crypto.openUnverifiedDelivery(
        sealed: file.name,
        recipientKeyPair: keyPair,
        context: SealContext.deliveryFile(item.id, file.id, 'name'),
      ));
    } catch (_) {
      return 'Document';
    }
  }

  /// Downloads a delivered file and opens it on this device. A chunked one
  /// is opened chunk by chunk and returned only once every chunk checked
  /// out (use [downloadDeliveryStream] to avoid holding a large one).
  Future<Uint8List> downloadDeliveryFile(
      InboxItem item, DeliveryFile file) async {
    if (file.isStream) {
      final all = BytesBuilder(copy: false);
      await downloadDeliveryStream(item, file, (piece) async => all.add(piece));
      return all.takeBytes();
    }
    final (keyPair, _) = _identity();
    final res = await api.get('/inbox/${item.id}/files/${file.id}/content')
        as Map<String, dynamic>;
    return crypto.openUnverifiedDelivery(
      sealed: SealedBytes.fromJson(res['content'] as Map<String, dynamic>),
      recipientKeyPair: keyPair,
      context: SealContext.deliveryFile(item.id, file.id, 'content'),
    );
  }

  /// Downloads a file a partner sent in chunks (ADR-023 Addendum B), checking
  /// each, and hands the opened pieces to [sink] in order. Throws
  /// [StreamFileException] (or an envelope error) if any chunk fails or the
  /// file doesn't end where it should: the caller must then throw away
  /// everything [sink] received.
  Future<void> downloadDeliveryStream(
    InboxItem item,
    DeliveryFile file,
    Future<void> Function(Uint8List piece) sink, {
    void Function(double done)? onProgress,
    void Function(int seconds)? onRetry,
  }) async {
    await for (final piece in _deliveryPieces(item, file,
        onProgress: onProgress, onRetry: onRetry)) {
      await sink(piece);
    }
  }

  /// The opened pieces of a chunked delivered file, one chunk at a time.
  /// The stream fails if any chunk doesn't open or the file doesn't end
  /// with the last chunk (the server's chunk count is only a hint).
  Stream<Uint8List> _deliveryPieces(InboxItem item, DeliveryFile file,
      {void Function(double done)? onProgress,
      void Function(int seconds)? onRetry}) async* {
    if (!file.isStream) {
      throw const StreamFileException('Not a stream file');
    }
    final (keyPair, _) = _identity();
    final opener = await crypto.openUnverifiedDeliveryStream(
      wrappedDek: file.contentWrappedDek,
      header: base64Decode(file.streamHeader),
      context: SealContext.deliveryFile(item.id, file.id, 'content'),
      recipientKeyPair: keyPair,
    );
    final count = file.chunkCount;
    if (count < 1 || count > streamChunkCount(streamFileMaxBytes)) {
      throw const StreamFileException('Bad chunk count');
    }
    for (var i = 0; i < count; i++) {
      final chunk = await _withRetries(
          () => api.getBytes('/inbox/${item.id}/files/${file.id}/chunks/$i'),
          onRetry: onRetry);
      yield await opener.openNext(chunk, last: i == count - 1);
      onProgress?.call((i + 1) / count);
    }
    opener.ensureFinished();
  }

  /// Stops approving [item] into [familyId] before anything is created when
  /// its files can't fit in the plan (ADR-023 Addendum B5). Only checked
  /// for the user's own families, whose plan is theirs; the server checks
  /// every family again when each file starts uploading.
  Future<void> _checkRoomForDelivery(InboxItem item, String familyId) async {
    if (item.files.isEmpty) return;
    final own = families.any((f) => f.id == familyId && f.isOwner);
    if (!own) return;
    final plan = await loadAccountPlan();
    if (plan == null || !plan.enforced) return;
    final spec = plan.spec;
    final need = item.files.fold<int>(0, (sum, f) => sum + f.sizeBytes);
    if (spec.storageMb == 0) {
      throw DeliveryNoRoom(
          "Your ${spec.name} plan doesn't include files, so this document "
          "can't be saved. Upgrade to save it.");
    }
    if (plan.storageUsedBytes + need > spec.storageMb * 1024 * 1024) {
      throw DeliveryNoRoom(
          "There isn't room for this document's files in your plan's "
          '${spec.storageLabel} of storage. Free up space or upgrade, then '
          'approve it again.');
    }
  }

  // ---------------------------------------------------------------------------
  // Partners (ADR-017 slice 1)
  // ---------------------------------------------------------------------------

  Future<List<PartnerConnection>> loadPartnerConnections() async {
    final res = await api.get('/partners/connections') as List;
    return [
      for (final c in res)
        PartnerConnection.fromJson(c as Map<String, dynamic>),
    ];
  }

  /// [action]: accept, decline, block or disconnect. The answer is recorded
  /// with the notice the user saw (ADR-015).
  Future<PartnerConnection> decidePartnerConnection(
      String connectionId, String action) async {
    final res = await api.post('/partners/connections/$connectionId/$action', {
      'notice_version': partnerConnectNoticeVersion,
      'notice_hash': await noticeHash(partnerConnectNotice),
    }) as Map<String, dynamic>;
    return PartnerConnection.fromJson(res);
  }

  // ---------------------------------------------------------------------------
  // Partners slice 2, messages and rights requests (ADR-017 slice 2)
  // ---------------------------------------------------------------------------

  /// Decided deliveries from the last 12 months (metadata only).
  Future<List<DeliveryHistoryItem>> loadDeliveryHistory() async {
    final res = await api.get('/inbox/history') as List;
    return [
      for (final d in res)
        DeliveryHistoryItem.fromJson(d as Map<String, dynamic>),
    ];
  }

  /// Who a delivery is for, opened on this device; null when the firm
  /// didn't say or it can't be opened.
  Future<String?> openDeliveryForPerson(InboxItem item) async {
    final sealed = item.forPerson;
    if (sealed == null) return null;
    final value =
        (await openDeliveryFields([sealed], deliveryId: item.id))[sealed.fieldKey];
    return value == null || value == unreadableValue ? null : value;
  }

  /// Reports a firm to Tijori, and blocks it when [block] (recorded with
  /// the connection notice, as Block in Connections).
  Future<void> reportPartner(String partnerId,
      {required String reason, String note = '', bool block = false}) async {
    await api.post('/partners/$partnerId/report', {
      'reason': reason,
      'note': note,
      'block': block,
      if (block) 'notice_version': partnerConnectNoticeVersion,
      if (block) 'notice_hash': await noticeHash(partnerConnectNotice),
    });
  }

  /// The partner decisions in the consent ledger, newest first, as
  /// (connection id, action, when).
  Future<List<(String, String, DateTime)>> loadPartnerConsentHistory() async {
    final res = await api.get('/consent') as List;
    return [
      for (final r in res.cast<Map<String, dynamic>>())
        if (r['purpose_id'] == 'partner_connection')
          (
            (r['relationship_id'] ?? '') as String,
            r['action'] as String,
            DateTime.parse(r['event_timestamp'] as String),
          ),
    ];
  }

  // ---------------------------------------------------------------------------
  // Sharing with a partner and partner requests (ADR-017 slice 3)
  // ---------------------------------------------------------------------------

  /// The firm's encryption key (only for firms the customer is connected
  /// with).
  Future<FirmKey> loadFirmKey(String partnerId) async {
    final res =
        await api.get('/partners/$partnerId/key') as Map<String, dynamic>;
    return FirmKey.fromJson(res);
  }

  /// Ready when the key is confirmed and matches what this phone pinned (or
  /// nothing is pinned yet); changed when the firm's key is different from
  /// the one this phone shared to before.
  Future<FirmKeyCheck> checkFirmKey(FirmKey key) async {
    if (!key.canReceive) return FirmKeyCheck.notReady;
    final seen = await store.readPinnedKey('firm:${key.partnerId}');
    return seen == null || seen == key.pin
        ? FirmKeyCheck.ready
        : FirmKeyCheck.changed;
  }

  /// The customer accepted the firm's new key.
  Future<void> acceptFirmKey(FirmKey key) =>
      store.savePinnedKey('firm:${key.partnerId}', key.pin);

  /// ADR-017 slice 4: the staff keys of a connected firm behind a portal.
  Future<StaffKeys> loadStaffKeys(String partnerId) async {
    final res = await api.get('/partners/$partnerId/staff-keys')
        as Map<String, dynamic>;
    return StaffKeys.fromJson(res);
  }

  /// Ready when the firm has staff keys and they are exactly the ones this
  /// phone remembered (or nothing is remembered yet); changed when any key
  /// was added, removed or replaced since this phone last shared. Sharing
  /// with the firm head (no staff assigned) always needs the customer's
  /// say-so first, even the first time.
  Future<FirmKeyCheck> checkStaffKeys(StaffKeys keys) async {
    if (!keys.canReceive) return FirmKeyCheck.notReady;
    final seen = await store.readPinnedKey('staff:${keys.partnerId}');
    if (seen == keys.pin) return FirmKeyCheck.ready;
    return seen == null && !keys.toHead
        ? FirmKeyCheck.ready
        : FirmKeyCheck.changed;
  }

  /// The customer accepted the firm's changed staff keys.
  Future<void> acceptStaffKeys(StaffKeys keys) =>
      store.savePinnedKey('staff:${keys.partnerId}', keys.pin);

  /// Who was added, removed or got a new key among the staff assigned to
  /// this customer, compared with what this phone last shared to.
  Future<StaffChange> staffChange(StaffKeys keys) async {
    final seen = StaffKeys.keysInPin(
        await store.readPinnedKey('staff:${keys.partnerId}') ?? '');
    final now = {for (final k in keys.keys) k.keyId: k.publicKey};
    List<String> sorted(Iterable<String> ids) => ids.toList()..sort();
    return StaffChange(
      added: sorted(now.keys.where((id) => !seen.containsKey(id))),
      removed: sorted(seen.keys.where((id) => !now.containsKey(id))),
      newKey: sorted(now.keys
          .where((id) => seen.containsKey(id) && seen[id] != now[id])),
    );
  }

  /// What a share to this firm is sealed to, and whether it can be used:
  /// the assigned staff for a firm behind a portal, otherwise the firm key.
  Future<(ShareKeys, FirmKeyCheck)> loadShareKeys(String partnerId,
      {required bool viaPortal}) async {
    if (viaPortal) {
      final keys = await loadStaffKeys(partnerId);
      return (ShareKeys.staff(keys), await checkStaffKeys(keys));
    }
    final key = await loadFirmKey(partnerId);
    return (ShareKeys.firm(key), await checkFirmKey(key));
  }

  /// The customer accepted the changed key or staff.
  Future<void> acceptShareKeys(ShareKeys keys) => keys.staff != null
      ? acceptStaffKeys(keys.staff!)
      : acceptFirmKey(keys.firm!);

  /// ADR-017 slice 4: the firm changed its name since the customer
  /// connected, and this phone hasn't shown it yet.
  Future<bool> needsRenameNotice(PartnerConnection c) async =>
      c.renamedSinceConnected &&
      await store.readPinnedKey('name:${c.partnerId}') != c.partnerName;

  /// The customer saw the name change.
  Future<void> acknowledgeRename(PartnerConnection c) =>
      store.savePinnedKey('name:${c.partnerId}', c.partnerName);

  /// Shares [fields] (name → value) and [files] with a firm. Each value is
  /// encrypted here to the firm's pinned key, with this account's key as
  /// sender, bound to the new share: a fresh copy, so the firm never holds a
  /// key to the vault. Files go one by one; the firm sees the share only
  /// when all have arrived.
  ///
  /// A firm behind a partner portal (ADR-017 slice 4) has no firm key:
  /// pass its [staffKeys] (the staff it assigned to this customer) instead
  /// of [firmKey]. Each value is then encrypted once and its key wrapped to
  /// each of them, so each opens it with the key on their own device.
  Future<PartnerShareInfo> shareWithPartner({
    FirmKey? firmKey,
    StaffKeys? staffKeys,
    required String category,
    required String purpose,
    required Map<String, String> fields,
    List<PartnerShareFileInput> files = const [],
    int accessDays = 30,
    String note = '',
    String? requestId,
    List<String> requestItemIds = const [],
    void Function(PartnerShareFileInput file, double done)? onFileProgress,
    void Function(int seconds)? onRetry,
  }) async {
    if ((firmKey == null) == (staffKeys == null)) {
      throw ArgumentError('Give either the firm key or the staff keys.');
    }
    final (keyPair, _) = _identity();
    final shareId = _newId();
    final String partnerId;
    final Map<String, dynamic> keyPart;
    final Future<Map<String, dynamic>> Function(List<int>, String) seal;
    // A file over 10 MB (ADR-023 Addendum A2): a fresh key for the chunks,
    // wrapped to the same readers as [seal] wraps to.
    final Future<({StreamSealer sealer, Map<String, dynamic> contentKey})>
            Function(String)
        startStream;
    if (firmKey != null) {
      if (await checkFirmKey(firmKey) != FirmKeyCheck.ready) {
        throw StateError("This partner's key isn't ready or has changed.");
      }
      await store.savePinnedKey('firm:${firmKey.partnerId}', firmKey.pin);
      final firm = SimplePublicKey(base64Decode(firmKey.publicKey!),
          type: KeyPairType.x25519);
      partnerId = firmKey.partnerId;
      keyPart = {
        'firm_public_key': firmKey.publicKey,
        'firm_key_version': firmKey.version,
      };
      seal = (data, context) async => (await crypto.encryptBytes(
            data: data,
            context: context,
            recipientPublicKey: firm,
            senderKeyPair: keyPair,
          ))
              .toJson();
      startStream = (context) async {
        final s = await crypto.startStreamFile(
            context: context, recipientPublicKey: firm, senderKeyPair: keyPair);
        return (sealer: s.sealer, contentKey: {'wrapped_dek': s.wrappedDek});
      };
    } else {
      final staff = staffKeys!;
      if (await checkStaffKeys(staff) != FirmKeyCheck.ready) {
        throw StateError("This firm's staff keys aren't ready or have changed.");
      }
      await acceptStaffKeys(staff);
      final readers = {
        for (final k in staff.keys)
          k.keyId: SimplePublicKey(base64Decode(k.publicKey),
              type: KeyPairType.x25519),
      };
      partnerId = staff.partnerId;
      keyPart = {
        'staff_keys': [
          for (final k in staff.keys)
            {'key_id': k.keyId, 'public_key': k.publicKey},
        ],
      };
      seal = (data, context) async => (await crypto.encryptBytesToMany(
            data: data,
            context: context,
            recipients: readers,
            senderKeyPair: keyPair,
          ))
              .toJson();
      startStream = (context) async {
        final s = await crypto.startStreamFileToMany(
            context: context, recipients: readers, senderKeyPair: keyPair);
        return (
          sealer: s.sealer,
          contentKey: <String, dynamic>{
            'wraps': [
              for (final e in s.wraps.entries)
                {'key_id': e.key, 'wrapped_dek': e.value},
            ],
          },
        );
      };
    }

    final res = await api.post('/me/partner-shares', {
      'id': shareId,
      'partner_id': partnerId,
      ...keyPart,
      'category': category,
      'purpose': purpose,
      'access_days': accessDays,
      if (requestId != null) 'request_id': requestId,
      'request_item_ids': requestItemIds,
      'fields': [
        for (final e in fields.entries)
          {
            'field_key': e.key,
            ...await seal(
                utf8.encode(e.value), SealContext.shareField(shareId, e.key)),
          },
      ],
      'files_expected': files.length,
      if (note.trim().isNotEmpty)
        'note': await seal(
            utf8.encode(note.trim()), SealContext.shareNote(shareId)),
      'notice_version': partnerShareNoticeVersion,
      'notice_hash': await noticeHash(partnerShareNotice),
    }) as Map<String, dynamic>;
    var info = PartnerShareInfo.fromJson(res);
    for (final f in files) {
      final fileId = _newId();
      final name = await seal(
          utf8.encode(f.name), SealContext.shareFile(shareId, fileId, 'name'));
      if (f.isChunked) {
        info = await _sendChunkedShareFile(
          shareId: shareId,
          fileId: fileId,
          file: f,
          name: name,
          start: await startStream(
              SealContext.shareFile(shareId, fileId, 'content')),
          onProgress:
              onFileProgress == null ? null : (done) => onFileProgress(f, done),
          onRetry: onRetry,
        );
        continue;
      }
      final out = await api.post('/me/partner-shares/$shareId/files', {
        'id': fileId,
        'kind': f.kind,
        'mime_type': f.mimeType,
        'size_bytes': f.sizeBytes,
        'name': name,
        'content': await seal(
            f.bytes!, SealContext.shareFile(shareId, fileId, 'content')),
      }) as Map<String, dynamic>;
      info = PartnerShareInfo.fromJson(out);
    }
    return info;
  }

  /// Sends one share file over 10 MB in chunks (ADR-023 Addendum A2): each
  /// 1 MiB piece of the customer's file is opened on this phone, sealed
  /// again under the share's own context with the new key in [start], and
  /// uploaded before the next is read, so the whole file is never in
  /// memory. A dropped chunk is sent again. If anything fails the share
  /// stays unfinished; the firm never sees it and the server drops it.
  Future<PartnerShareInfo> _sendChunkedShareFile({
    required String shareId,
    required String fileId,
    required PartnerShareFileInput file,
    required Map<String, dynamic> name,
    required ({StreamSealer sealer, Map<String, dynamic> contentKey}) start,
    void Function(double done)? onProgress,
    void Function(int seconds)? onRetry,
  }) async {
    final size = file.sizeBytes;
    if (size > streamFileMaxBytes) {
      throw StateError('Files must be 200 MB or smaller');
    }
    try {
      await api.post('/me/partner-shares/$shareId/files/uploads', {
        'id': fileId,
        'kind': file.kind,
        'mime_type': file.mimeType,
        'size_bytes': size,
        'name': name,
        'content_key': start.contentKey,
        'stream_header': base64Encode(start.sealer.header),
        'chunk_size': streamChunkSize,
      });
    } on ApiException catch (e) {
      // Chunked files are off on the server (404) or the firm doesn't read
      // them (409).
      if (e.statusCode == 404 || e.statusCode == 409) {
        throw PartnerFileTooLarge(file.name);
      }
      rethrow;
    }
    final base = '/me/partner-shares/$shareId/files/$fileId';
    final count = streamChunkCount(size);
    var index = 0;
    Future<void> send(Uint8List piece) async {
      if (index >= count || piece.length != streamPlainChunkLength(size, index)) {
        throw StateError('The file changed while reading');
      }
      final sealed =
          await start.sealer.sealNext(piece, last: index == count - 1);
      final n = index;
      await _withRetries(() => api.putBytes('$base/chunks/$n', sealed),
          onRetry: onRetry);
      index++;
      onProgress?.call(index / count);
    }

    // The pieces come as the vault file's own chunks; cut them again to
    // exactly 1 MiB in case a source ever differs.
    var pending = BytesBuilder(copy: false);
    await file.read!((piece) async {
      pending.add(piece);
      while (pending.length >= streamChunkSize) {
        final all = pending.takeBytes();
        pending = BytesBuilder(copy: false)
          ..add(Uint8List.sublistView(all, streamChunkSize));
        await send(Uint8List.sublistView(all, 0, streamChunkSize));
      }
    });
    if (pending.length > 0) await send(pending.takeBytes());
    if (index != count || !start.sealer.finished) {
      throw StateError('The file changed while reading');
    }
    final res =
        await _withRetries(() => api.post('$base/complete'), onRetry: onRetry);
    return PartnerShareInfo.fromJson(res as Map<String, dynamic>);
  }

  /// Everything shared with firms, newest first, with each access log.
  Future<List<PartnerShareInfo>> loadPartnerShares() async {
    final res = await api.get('/me/partner-shares') as List;
    return [
      for (final s in res) PartnerShareInfo.fromJson(s as Map<String, dynamic>),
    ];
  }

  /// Stops a share: the firm can no longer fetch it (copies it already
  /// downloaded can't be taken back). Recorded as a withdrawal.
  Future<PartnerShareInfo> revokePartnerShare(String shareId) async {
    final res = await api.post('/me/partner-shares/$shareId/revoke', {
      'notice_version': partnerShareNoticeVersion,
      'notice_hash': await noticeHash(partnerShareNotice),
    }) as Map<String, dynamic>;
    return PartnerShareInfo.fromJson(res);
  }

  /// What firms asked for, with item names, the reason and who it's for
  /// opened on this phone.
  Future<List<PartnerRequestInfo>> loadPartnerRequests() async {
    final res = await api.get('/me/partner-requests') as List;
    final (keyPair, _) = _identity();
    Future<String?> open(Object? sealed, String context) async {
      if (sealed is! Map<String, dynamic>) return null;
      try {
        return utf8.decode(await crypto.openUnverifiedDelivery(
          sealed: SealedBytes.fromJson(sealed),
          recipientKeyPair: keyPair,
          context: context,
        ));
      } catch (_) {
        return null;
      }
    }

    return [
      for (final r in res.cast<Map<String, dynamic>>())
        PartnerRequestInfo(
          id: r['id'] as String,
          partnerId: r['partner_id'] as String,
          partnerName: r['partner_name'] as String,
          partnerKind: (r['partner_kind'] ?? '') as String,
          via: (r['via'] ?? '') as String,
          purpose: r['purpose'] as String,
          dueDate: DateTime.parse(r['due_date'] as String),
          status: r['status'] as String,
          createdAt: DateTime.parse(r['created_at'] as String),
          reason: await open(
              r['reason'], SealContext.requestReason(r['id'] as String)),
          forPerson: await open(
              r['for_person'], SealContext.requestForPerson(r['id'] as String)),
          items: [
            for (final i in (r['items'] as List).cast<Map<String, dynamic>>())
              PartnerRequestItem(
                id: i['id'] as String,
                category: i['category'] as String,
                subtype: (i['subtype'] ?? '') as String,
                name: await open(
                        i['name'],
                        SealContext.requestItemName(
                            r['id'] as String, i['id'] as String)) ??
                    (i['subtype'] ?? 'Document') as String,
                status: i['status'] as String,
              ),
          ],
        ),
    ];
  }

  /// Declines [itemIds] of a request, or every open item when empty.
  Future<void> declinePartnerRequest(String requestId,
      {List<String> itemIds = const []}) async {
    await api
        .post('/me/partner-requests/$requestId/decline', {'item_ids': itemIds});
  }

  /// Messages and rights requests are switched on on this server
  /// (TIJORI_SUPPORT). Checked once; null until then.
  bool? supportAvailable;

  Future<bool> checkSupportAvailable() async {
    if (supportAvailable != null) return supportAvailable!;
    try {
      await api.get('/support/threads');
      supportAvailable = true;
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      supportAvailable = false;
    }
    notifyListeners();
    return supportAvailable!;
  }

  Future<List<SupportThread>> loadSupportThreads() async {
    final res = await api.get('/support/threads') as List;
    return [
      for (final t in res) SupportThread.fromJson(t as Map<String, dynamic>),
    ];
  }

  Future<SupportThread> loadSupportThread(String id) async => SupportThread.fromJson(
      await api.get('/support/threads/$id') as Map<String, dynamic>);

  Future<SupportThread> sendSupportMessage({
    required String kind,
    required String subject,
    required String body,
    String? partnerId,
  }) async =>
      SupportThread.fromJson(await api.post('/support/threads', {
        'kind': kind,
        'subject': subject,
        'body': body,
        if (partnerId != null) 'partner_id': partnerId,
      }) as Map<String, dynamic>);

  Future<SupportThread> replySupportThread(String id, String body) async =>
      SupportThread.fromJson(await api.post(
          '/support/threads/$id/messages', {'body': body}) as Map<String, dynamic>);

  Future<List<RightsRequest>> loadRightsRequests() async {
    final res = await api.get('/support/rights') as List;
    return [
      for (final r in res) RightsRequest.fromJson(r as Map<String, dynamic>),
    ];
  }

  Future<RightsRequest> sendRightsRequest(String right, String details) async =>
      RightsRequest.fromJson(await api.post(
              '/support/rights', {'right': right, 'details': details})
          as Map<String, dynamic>);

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
