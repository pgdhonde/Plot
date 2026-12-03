import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../widgets/vault_doors_layer.dart';
import '../widgets/password_field.dart';
import '../core/api_client.dart';
import '../core/app_lock.dart';
import '../core/platform.dart';
import '../core/screen_security.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';

/// Asks for the Tijori password. Null if cancelled.
Future<String?> askPassword(BuildContext context, {required String reason}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(reason: reason),
    );

/// Owns its text controller, so it is disposed only after the closing
/// animation has finished with it.
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.reason});

  final String reason;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Enter your password'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.reason, style: const TextStyle(color: TijoriTheme.muted)),
          const SizedBox(height: 12),
          PasswordField(
            controller: _controller,
            autofocus: true,
            onSubmitted: (v) => Navigator.pop(context, v),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

/// Asks for the password and checks it with the server (ADR-009). True if
/// it was right. Shows a message when it wasn't.
Future<bool> confirmWithPassword(BuildContext context,
    {required String reason}) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final pw = await askPassword(context, reason: reason);
  if (pw == null || pw.isEmpty) return false;
  try {
    if (await state.checkPassword(pw)) return true;
    messenger.showSnackBar(
        const SnackBar(content: Text('Wrong password. Nothing was changed.')));
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(
        content: Text(e.statusCode == 429
            ? 'Too many tries. Please wait a few minutes.'
            : "Couldn't check your password: ${e.message}")));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(
        content: Text("You're offline. Connect to check your password.")));
  }
  return false;
}

/// Shown instead of the app while it is locked.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_password.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final state = context.read<AppState>();
    UnlockResult result;
    try {
      result = await state.unlock(_password.text);
    } catch (e) {
      result = UnlockResult.wrong;
      _error = "Couldn't unlock: $e";
    }
    if (!mounted) return;
    _password.clear();
    setState(() {
      _busy = false;
      _error = switch (result) {
        UnlockResult.unlocked || UnlockResult.signedOut => null,
        UnlockResult.wrong => _error ?? 'Wrong password. Try again.',
        UnlockResult.tooManyTries =>
          'Too many tries. Please wait a few minutes.',
        UnlockResult.offline => "You're offline. Connect to unlock Tijori.",
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final name = context.select<AppState, String>((s) => s.displayName);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.lock_outline,
                      size: 44, color: TijoriTheme.accent),
                  const SizedBox(height: 14),
                  const Text('Tijori is locked',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(
                    name.isEmpty
                        ? 'Enter your password to continue.'
                        : 'Enter your password to continue, $name.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: TijoriTheme.muted),
                  ),
                  const SizedBox(height: 22),
                  PasswordField(
                    controller: _password,
                    autofocus: true,
                    enabled: !_busy,
                    onSubmitted: (_) => _unlock(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error!,
                        style: const TextStyle(color: Color(0xFFC5221F))),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _unlock,
                    child: Text(_busy ? 'Unlocking…' : 'Unlock'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : () => signOutWithDoors(context),
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A plain cover shown over Tijori while it is in the background, so the
/// app switcher shows no details.
class PrivacyCover extends StatelessWidget {
  const PrivacyCover({super.key});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFFF7F9FE),
      child: Center(
        child: Icon(Icons.lock_outline, size: 48, color: TijoriTheme.accent),
      ),
    );
  }
}

/// More → Password checks.
class PasswordChecksScreen extends StatefulWidget {
  const PasswordChecksScreen({super.key});

  @override
  State<PasswordChecksScreen> createState() => _PasswordChecksScreenState();
}

class _PasswordChecksScreenState extends State<PasswordChecksScreen> {
  /// Changing these always needs the password; once per visit.
  bool _confirmed = false;

  Future<void> _change(PasswordChecks next) async {
    if (!_confirmed) {
      _confirmed = await confirmWithPassword(context,
          reason: 'Changing password checks needs your password.');
      if (!_confirmed || !mounted) return;
    }
    await context
        .read<AppState>()
        .savePasswordChecks(next.copyWith(offered: true));
  }

  String _after(int minutes) => switch (minutes) {
        0 => 'Immediately',
        1 => '1 min',
        _ => '$minutes min',
      };

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AppState>().passwordChecks;
    return Scaffold(
      appBar: AppBar(title: const Text('Password checks')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Choose when Tijori asks for your password. We recommend '
            'keeping all of them on.',
            style: TextStyle(color: TijoriTheme.muted),
          ),
          const SizedBox(height: 12),
          Surface(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Ask when opening Tijori'),
                  subtitle: const Text(
                      'After Tijori has been in the background, and when the '
                      'screen turns off.'),
                  value: c.lockOnOpen,
                  onChanged: (v) => _change(c.copyWith(lockOnOpen: v)),
                ),
                if (c.lockOnOpen)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final m in PasswordChecks.lockAfterChoices)
                          ChoiceChip(
                            label: Text(_after(m)),
                            selected: c.lockAfterMinutes == m,
                            onSelected: (_) =>
                                _change(c.copyWith(lockAfterMinutes: m)),
                          ),
                      ],
                    ),
                  ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Ask before showing a hidden number'),
                  subtitle: const Text(
                      'Account and policy numbers stay hidden until you '
                      'enter your password.'),
                  value: c.askBeforeReveal,
                  onChanged: (v) => _change(c.copyWith(askBeforeReveal: v)),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('Ask before deleting a record'),
                  value: c.askBeforeDelete,
                  onChanged: (v) => _change(c.copyWith(askBeforeDelete: v)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Always asked: making backup codes, deleting your account and '
            'changing these settings. After 15 minutes away from Tijori, '
            "you're signed out and sign in again with your email and "
            'password.',
            style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted),
          ),
        ],
      ),
    );
  }
}

/// One-time card on Home offering the password checks.
class PasswordChecksOffer extends StatelessWidget {
  const PasswordChecksOffer({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    return Material(
      color: const Color(0xFFEFF4FF),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            const Icon(Icons.lock_outline, color: TijoriTheme.accent),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Tijori asks for your password when you come back to it, '
                'before showing hidden numbers and before deleting a record.',
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const PasswordChecksScreen())),
              child: const Text('Change'),
            ),
            TextButton(
              onPressed: () => state.savePasswordChecks(
                  state.passwordChecks.copyWith(offered: true)),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sits above every screen (MaterialApp.builder). Locks Tijori after time
/// in the background or when the screen turns off, closes open screens when
/// it locks (they may hold decrypted details), and covers the app while it
/// is in the background so the app switcher shows nothing (ADR-009).
class AppLockLayer extends StatefulWidget {
  const AppLockLayer({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<AppLockLayer> createState() => _AppLockLayerState();
}

class _AppLockLayerState extends State<AppLockLayer>
    with WidgetsBindingObserver {
  late final AppState _state = context.read<AppState>();
  StreamSubscription<void>? _screenOff;
  Timer? _webClock;
  Timer? _keepAlive;
  bool _covered = false;
  bool _wasLocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ScreenSecurity.instance.listen();
    _screenOff = ScreenSecurity.instance.screenOff
        .listen((_) => _state.screenTurnedOff());
    _state.addListener(_onState);
    if (AppPlatform.isWeb) {
      // Lock after 10 minutes without use; sign out after 12 hours.
      _webClock = Timer.periodic(
          const Duration(seconds: 30), (_) => _state.webTick(DateTime.now()));
      HardwareKeyboard.instance.addHandler(_onKey);
    } else {
      // The server ends app sign-ins after 15 minutes without contact:
      // renew while Tijori is open, so only time away signs out.
      _keepAlive = Timer.periodic(const Duration(minutes: 5),
          (_) => unawaited(_state.keepSignInAlive()));
    }
  }

  bool _onKey(KeyEvent _) {
    _state.webActivity(DateTime.now());
    return false;
  }

  void _onState() {
    if (_state.locked && !_wasLocked) {
      widget.navigatorKey.currentState?.popUntil((r) => r.isFirst);
    }
    _wasLocked = _state.locked;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (OutsideApp.active) return;
        _state.appPaused(DateTime.now());
        // Phones snapshot the app for the switcher as it goes inactive. On
        // desktop, inactive only means another window has focus.
        final phone = defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS;
        if (s == AppLifecycleState.inactive && !phone) return;
        if (_state.authenticated && !_covered) setState(() => _covered = true);
      case AppLifecycleState.resumed:
        if (_covered) setState(() => _covered = false);
        _state.appResumed(DateTime.now());
        unawaited(_state.checkStillActive());
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _screenOff?.cancel();
    _webClock?.cancel();
    _keepAlive?.cancel();
    if (AppPlatform.isWeb) HardwareKeyboard.instance.removeHandler(_onKey);
    _state.removeListener(_onState);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = Stack(
      textDirection: TextDirection.ltr,
      children: [
        widget.child,
        if (_covered) const Positioned.fill(child: PrivacyCover()),
      ],
    );
    if (!AppPlatform.isWeb) return page;
    void used(PointerEvent _) => _state.webActivity(DateTime.now());
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: used,
      onPointerHover: used,
      onPointerSignal: used,
      child: page,
    );
  }
}
