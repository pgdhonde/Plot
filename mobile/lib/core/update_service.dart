import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_update/in_app_update.dart';

import 'api_client.dart';
import 'app_info.dart';
import 'secure_store.dart';

/// Where this app gets its updates. The website is always current.
enum UpdatePlatform { none, android, ios }

UpdatePlatform get currentUpdatePlatform {
  if (kIsWeb) return UpdatePlatform.none;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => UpdatePlatform.android,
    TargetPlatform.iOS => UpdatePlatform.ios,
    _ => UpdatePlatform.none,
  };
}

/// This build's number: the part after "+" in [appVersion].
int get currentBuild => int.tryParse(appVersion.split('+').last) ?? 0;

/// What Google Play says about a newer version.
class PlayUpdateInfo {
  const PlayUpdateInfo({
    required this.available,
    this.versionCode,
    this.flexibleAllowed = true,
    this.immediateAllowed = true,
  });

  final bool available;
  final int? versionCode;
  final bool flexibleAllowed;
  final bool immediateAllowed;
}

/// Google Play's in-app update (Android). Tests pass a fake.
abstract class PlayUpdater {
  /// Null when Google Play can't tell (not installed from Play, offline).
  Future<PlayUpdateInfo?> check();

  /// Asks Google Play to download the update in the background. Completes
  /// when it's downloaded (true), or false if the person said no or it
  /// failed.
  Future<bool> startFlexible();

  /// Installs a downloaded update; Android restarts Tijori.
  Future<void> completeFlexible();

  /// Google Play's own full-screen update. False if it didn't happen.
  Future<bool> performImmediate();
}

class GooglePlayUpdater implements PlayUpdater {
  @override
  Future<PlayUpdateInfo?> check() async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      return PlayUpdateInfo(
        available:
            info.updateAvailability == UpdateAvailability.updateAvailable,
        versionCode: info.availableVersionCode,
        flexibleAllowed: info.flexibleUpdateAllowed,
        immediateAllowed: info.immediateUpdateAllowed,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> startFlexible() async {
    try {
      return await InAppUpdate.startFlexibleUpdate() == AppUpdateResult.success;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> completeFlexible() => InAppUpdate.completeFlexibleUpdate();

  @override
  Future<bool> performImmediate() async {
    try {
      return await InAppUpdate.performImmediateUpdate() ==
          AppUpdateResult.success;
    } catch (_) {
      return false;
    }
  }
}

/// Where an optional update stands.
enum UpdateStage { none, offered, downloading, ready }

/// The in-app update: a required update when this build is below the
/// server's minimum (GET /app/version), else an optional one when Google
/// Play (Android) or the server (iPhone) knows a newer build. Offline or on
/// any error nothing is shown and nothing is blocked.
///
/// The minimum is a convenience, not a security control: a modified old
/// app can ignore it.
class UpdateService extends ChangeNotifier {
  UpdateService({
    required this.api,
    required this.store,
    UpdatePlatform? platform,
    int? build,
    this.play,
    DateTime Function()? clock,
  })  : platform = platform ?? currentUpdatePlatform,
        build = build ?? currentBuild,
        _clock = clock ?? DateTime.now;

  final ApiClient api;
  final SecureStore store;
  final UpdatePlatform platform;
  final int build;
  final PlayUpdater? play;
  final DateTime Function() _clock;

  /// "Not now" keeps an optional update quiet this long.
  static const snoozeFor = Duration(days: 3);

  /// Checked at most this often (at start, then when Tijori comes back).
  static const checkEvery = Duration(hours: 24);

  /// This build is below the minimum: nothing else can be used.
  bool required = false;

  UpdateStage stage = UpdateStage.none;

  /// The newer build, when known (shown as "Version …").
  int? latestBuild;

  /// Tijori's App Store number, for the iPhone's App Store page; "" if
  /// unknown (then there's no button).
  String iosStoreId = '';

  /// Google Play can do its full-screen update here.
  bool immediateAllowed = false;

  DateTime? _lastCheck;
  bool _checking = false;

  /// At start, and when Tijori comes back if a day has passed.
  Future<void> checkIfDue() async {
    final last = _lastCheck;
    if (last != null && _clock().difference(last) < checkEvery) return;
    await check();
  }

  Future<void> check() async {
    if (platform == UpdatePlatform.none || _checking) return;
    _checking = true;
    try {
      _lastCheck = _clock();
      final res = await api.get('/app/version') as Map<String, dynamic>;
      final mine = (res[platform.name] as Map?)?.cast<String, dynamic>() ?? {};
      final min = (mine['min'] as num?)?.toInt() ?? 0;
      iosStoreId = _digits(mine['store_id']);
      final PlayUpdateInfo? fromPlay =
          platform == UpdatePlatform.android ? await play?.check() : null;
      immediateAllowed = fromPlay?.immediateAllowed ?? false;
      if (min > build) {
        required = true;
        latestBuild = fromPlay?.versionCode;
        notifyListeners();
        return;
      }
      required = false;
      if (stage != UpdateStage.none) {
        notifyListeners();
        return; // already offered, downloading or ready
      }
      final int? newer = switch (platform) {
        UpdatePlatform.android =>
          fromPlay != null && fromPlay.available && fromPlay.flexibleAllowed
              ? (fromPlay.versionCode ?? build + 1)
              : null,
        UpdatePlatform.ios => ((mine['latest'] as num?)?.toInt() ?? 0) > build
            ? (mine['latest'] as num).toInt()
            : null,
        UpdatePlatform.none => null,
      };
      if (newer != null && !await _snoozed()) {
        latestBuild = newer;
        stage = UpdateStage.offered;
      }
      notifyListeners();
    } catch (_) {
      // Offline, an older server or an odd answer: show nothing.
    } finally {
      _checking = false;
    }
  }

  /// "Not now" on an optional update.
  Future<void> notNow() async {
    stage = UpdateStage.none;
    notifyListeners();
    try {
      await store.saveUpdateSnoozedUntil(_clock().add(snoozeFor));
    } catch (_) {}
  }

  /// "Update" on Android: download in the background, then offer Restart.
  Future<void> startDownload() async {
    final p = play;
    if (p == null) return;
    stage = UpdateStage.downloading;
    notifyListeners();
    final ok = await p.startFlexible();
    stage = ok ? UpdateStage.ready : UpdateStage.none;
    notifyListeners();
  }

  /// "Restart": installs the downloaded update; Android reopens Tijori.
  Future<void> restartToUpdate() async {
    try {
      await play?.completeFlexible();
    } catch (_) {
      // Google Play installs it the next time Tijori closes.
    }
  }

  /// "Update now" on the required screen (Android). False if Google Play
  /// couldn't.
  Future<bool> updateNow() async => await play?.performImmediate() ?? false;

  /// The person dismissed the iPhone alert or opened the App Store.
  void offerHandled() {
    if (stage == UpdateStage.offered) {
      stage = UpdateStage.none;
      notifyListeners();
    }
  }

  Future<bool> _snoozed() async {
    try {
      final until = await store.readUpdateSnoozedUntil();
      return until != null && _clock().isBefore(until);
    } catch (_) {
      return false;
    }
  }

  static String _digits(Object? v) {
    final s = (v is String ? v : '').trim();
    return s.isNotEmpty && RegExp(r'^\d+$').hasMatch(s) ? s : '';
  }
}
