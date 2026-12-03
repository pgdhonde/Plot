import 'dart:convert';

/// When Tijori asks for the password (ADR-009). Each is the user's choice,
/// recommended on. Backup codes, devices, deleting the account and changing
/// these settings always ask, whatever is set here.
class PasswordChecks {
  const PasswordChecks({
    this.lockOnOpen = true,
    this.lockAfterMinutes = 5,
    this.askBeforeReveal = true,
    this.askBeforeDelete = true,
    this.offered = false,
  });

  /// Lock when the app comes back after [lockAfterMinutes] away, and when
  /// the screen turns off.
  final bool lockOnOpen;

  /// 0 (immediately), 1 or 5. After 15 minutes away Tijori signs out
  /// anyway (AppState.idleSignOut), so there's no longer choice.
  final int lockAfterMinutes;

  /// Ask before showing a hidden number.
  final bool askBeforeReveal;

  /// Ask before deleting a record.
  final bool askBeforeDelete;

  /// The user has seen the offer (after signup, or the card on Home).
  final bool offered;

  static const lockAfterChoices = [0, 1, 5];

  bool get allOn => lockOnOpen && askBeforeReveal && askBeforeDelete;

  PasswordChecks copyWith({
    bool? lockOnOpen,
    int? lockAfterMinutes,
    bool? askBeforeReveal,
    bool? askBeforeDelete,
    bool? offered,
  }) =>
      PasswordChecks(
        lockOnOpen: lockOnOpen ?? this.lockOnOpen,
        lockAfterMinutes: lockAfterMinutes ?? this.lockAfterMinutes,
        askBeforeReveal: askBeforeReveal ?? this.askBeforeReveal,
        askBeforeDelete: askBeforeDelete ?? this.askBeforeDelete,
        offered: offered ?? this.offered,
      );

  String encode() => jsonEncode({
        'lock_on_open': lockOnOpen,
        'lock_after_minutes': lockAfterMinutes,
        'ask_before_reveal': askBeforeReveal,
        'ask_before_delete': askBeforeDelete,
        'offered': offered,
      });

  /// Unreadable or missing settings fall back to the recommended ones.
  static PasswordChecks decode(String? json) {
    if (json == null) return const PasswordChecks();
    try {
      final j = jsonDecode(json) as Map<String, dynamic>;
      final minutes = j['lock_after_minutes'];
      return PasswordChecks(
        lockOnOpen: j['lock_on_open'] != false,
        lockAfterMinutes:
            lockAfterChoices.contains(minutes) ? minutes as int : 5,
        askBeforeReveal: j['ask_before_reveal'] != false,
        askBeforeDelete: j['ask_before_delete'] != false,
        offered: j['offered'] == true,
      );
    } catch (_) {
      return const PasswordChecks();
    }
  }

  /// Should coming back after [away] lock the app?
  bool locksAfter(Duration away) =>
      lockOnOpen && away >= Duration(minutes: lockAfterMinutes);
}

/// Result of typing the password on the lock screen.
enum UnlockResult { unlocked, wrong, signedOut, tooManyTries, offline }

/// Tijori leaves the screen on purpose — camera, file picker, print dialog —
/// and coming back from that shouldn't lock it. Turning the screen off
/// still locks.
abstract final class OutsideApp {
  static int _depth = 0;

  static bool get active => _depth > 0;

  static Future<T> run<T>(Future<T> Function() action) async {
    _depth++;
    try {
      return await action();
    } finally {
      _depth--;
    }
  }
}
