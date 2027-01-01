import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/api_client.dart';
import 'core/billing_service.dart';
import 'core/crypto_service.dart';
import 'core/features.dart';
import 'core/platform.dart';
import 'core/reminder_service.dart';
import 'core/secure_store.dart';
import 'core/update_service.dart';
import 'screens/alarm_screen.dart';
import 'screens/home_shell.dart';
import 'screens/lock_screen.dart';
import 'screens/plans_screen.dart';
import 'screens/login_screen.dart';
import 'screens/update_required_screen.dart';
import 'state/app_state.dart';
import 'theme.dart';
import 'widgets/signed_in_web_guard.dart';
import 'widgets/update_prompts.dart';
import 'widgets/vault_doors_layer.dart';

/// Base URL of the FastAPI backend.
///
/// Local development on a phone or emulator: run
/// `adb reverse tcp:8000 tcp:8000` so the device's 127.0.0.1:8000 reaches the
/// backend on this PC over USB. Override with
/// `--dart-define=TIJORI_API=https://...` for other environments.
const String _configuredApi = String.fromEnvironment('TIJORI_API');

/// The website talks to the server it was loaded from, on the same address
/// (ADR-008), unless a build sets TIJORI_API.
String get apiBaseUrl => _configuredApi.isNotEmpty
    ? _configuredApi
    : AppPlatform.isWeb
        ? Uri.base.origin
        : 'http://127.0.0.1:8000';

void main() {
  runApp(const TijoriApp());
}

class TijoriApp extends StatelessWidget {
  const TijoriApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppState(
        api: ApiClient(baseUrl: apiBaseUrl),
        crypto: CryptoService(),
        // The web keeps nothing in the browser yet (ADR-008 Part 1).
        store: AppPlatform.isWeb
            ? SecureStore(MemorySecureStorage())
            : SecureStore(),
        // Plans are bought through Google Play in the Android app and the
        // App Store in the iPhone app (ADR-018 phase 5); never on the web.
        playStore: pricingEnabled &&
                !AppPlatform.isWeb &&
                defaultTargetPlatform == TargetPlatform.android
            ? GooglePlayGateway()
            : null,
        appStore: pricingEnabled &&
                !AppPlatform.isWeb &&
                defaultTargetPlatform == TargetPlatform.iOS
            ? AppleAppStoreGateway()
            : null,
        // In-app update from Google Play; the iPhone opens the App Store.
        playUpdater: !AppPlatform.isWeb &&
                defaultTargetPlatform == TargetPlatform.android
            ? GooglePlayUpdater()
            : null,
      ),
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        title: 'Tijori.ai',
        debugShowCheckedModeBanner: false,
        theme: TijoriTheme.build(),
        // App lock and app-switcher cover over every screen (ADR-009).
        builder: (context, child) => AppLockLayer(
          navigatorKey: _navigatorKey,
          // The vault doors cover every screen while they move.
          child: VaultDoorsLayer(
            // "Downloading the update…" / "Restart", above every screen.
            child: UpdateBarLayer(
              updates: context.read<AppState>().updates,
              child: child!,
            ),
          ),
        ),
        home: const _Root(),
      ),
    );
  }
}

final _navigatorKey = GlobalKey<NavigatorState>();

class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  StreamSubscription<AlarmPayload>? _alarmSub;

  @override
  void initState() {
    super.initState();
    final reminders = context.read<AppState>().reminders;
    // A plan's limit stopped a request (ADR-018): offer an upgrade. The
    // server only refuses for a plan limit while plans are switched on.
    context.read<AppState>().api.onPlanLimit = _showUpgrade;
    // An alarm that launched the app (e.g. full screen on a locked phone),
    // and alarms tapped while it is running, open the alarm page — before
    // sign-in if need be.
    reminders.launchAlarm().then((alarm) {
      if (alarm != null) _showAlarm(alarm);
    });
    _alarmSub = reminders.alarmOpened.listen(_showAlarm);
    // In-app update: checked at start and, once a day, when Tijori comes
    // back; an optional one is offered once.
    _updates = context.read<AppState>().updates..addListener(_offerUpdate);
    unawaited(_updates.check());
    _lifecycle = AppLifecycleListener(
        onResume: () => unawaited(_updates.checkIfDue()));
  }

  late final UpdateService _updates;
  late final AppLifecycleListener _lifecycle;
  bool _offering = false;

  Future<void> _offerUpdate() async {
    final navigator = _navigatorKey.currentContext;
    if (_offering ||
        navigator == null ||
        _updates.required ||
        _updates.stage != UpdateStage.offered) {
      return;
    }
    _offering = true;
    await showUpdateOffer(navigator, _updates);
    _offering = false;
  }

  bool _showingUpgrade = false;

  Future<void> _showUpgrade(String message) async {
    final navigator = _navigatorKey.currentContext;
    if (_showingUpgrade || navigator == null) return;
    _showingUpgrade = true;
    await showUpgradeSheet(navigator, message);
    _showingUpgrade = false;
  }

  int? _showingAlarm;

  Future<void> _showAlarm(AlarmPayload alarm) async {
    // The same alarm can arrive twice (timer + tapping its banner).
    if (_showingAlarm == alarm.notificationId) return;
    _showingAlarm = alarm.notificationId;
    await _navigatorKey.currentState?.push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => AlarmScreen(
        alarm: alarm,
        reminders: context.read<AppState>().reminders,
      ),
    ));
    _showingAlarm = null;
  }

  @override
  void dispose() {
    _alarmSub?.cancel();
    _updates.removeListener(_offerUpdate);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return ListenableBuilder(
      listenable: _updates,
      // Below the minimum build: nothing else, not even sign-in.
      builder: (context, _) => _updates.required
          ? UpdateRequiredScreen(updates: _updates)
          : _signedInOrNot(state),
    );
  }

  Widget _signedInOrNot(AppState state) {
    if (!state.authenticated) return const LoginScreen();
    // One guard for both, so locking doesn't switch the leave warning off.
    return SignedInWebGuard(
      child: state.locked ? const LockScreen() : const HomeShell(),
    );
  }
}
