import 'dart:async';

import 'package:flutter/foundation.dart';

/// Where the vault doors are. The doors themselves are drawn by
/// VaultDoorsLayer (widgets/vault_doors_layer.dart); this only says what
/// they should be doing, so AppState can drive them without any widgets.
enum DoorPhase {
  /// No doors: the app as normal.
  idle,

  /// Closed over the screen while a successful sign-in finishes loading.
  holding,

  /// Sliding open to reveal the app.
  opening,

  /// Sliding shut over the app (the user signed out).
  closing,

  /// Shut and locked; the sign-out runs behind them.
  sealed,
}

class VaultDoorsController extends ChangeNotifier {
  DoorPhase _phase = DoorPhase.idle;
  DoorPhase get phase => _phase;
  bool get busy => _phase != DoorPhase.idle;

  Completer<void>? _sealed;

  void _set(DoorPhase p) {
    if (_phase == p) return;
    _phase = p;
    notifyListeners();
  }

  /// Sign-in succeeded: cover the screen while the vault is loaded.
  void hold() {
    if (_phase == DoorPhase.idle) _set(DoorPhase.holding);
  }

  /// Everything is loaded: open the doors.
  void open() {
    if (_phase == DoorPhase.holding || _phase == DoorPhase.idle) {
      _set(DoorPhase.opening);
    }
  }

  /// Sign-in didn't complete after all: take the doors away.
  void cancel() {
    if (_phase == DoorPhase.holding || _phase == DoorPhase.opening) {
      _set(DoorPhase.idle);
    }
  }

  /// The doors finished opening (or were skipped).
  void opened() {
    if (_phase == DoorPhase.opening) _set(DoorPhase.idle);
  }

  /// Close the doors; completes once they are shut and locked.
  Future<void> close() {
    if (_phase == DoorPhase.closing || _phase == DoorPhase.sealed) {
      return _sealed?.future ?? Future.value();
    }
    _sealed = Completer<void>();
    _set(DoorPhase.closing);
    return _sealed!.future;
  }

  /// The doors are shut (or the closing was skipped).
  void shut() {
    if (_phase != DoorPhase.closing) return;
    _set(DoorPhase.sealed);
    _sealed?.complete();
    _sealed = null;
  }

  /// Signed out: take the doors away to show the sign-in screen.
  void finishClose() {
    if (_phase == DoorPhase.sealed || _phase == DoorPhase.closing) {
      _sealed?.complete();
      _sealed = null;
      _set(DoorPhase.idle);
    }
  }
}
