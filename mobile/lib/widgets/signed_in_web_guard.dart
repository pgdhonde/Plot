import 'package:flutter/material.dart';

import '../core/leave_warning.dart';
import '../core/platform.dart';

/// Keeps a web sign-in from being lost by accident. It lives only in the
/// open page (ADR-008), so leaving the page signs out; a refresh still does.
///
/// On the web, while signed in (main screen or lock screen):
/// - the browser's back button goes back through Tijori's screens but never
///   leaves Tijori from the main screen;
/// - leaving, refreshing or closing the tab asks "Leave site?" first.
///
/// In the apps it changes nothing: back on the main screen closes the app
/// as before.
class SignedInWebGuard extends StatefulWidget {
  const SignedInWebGuard({super.key, required this.child});

  final Widget child;

  @override
  State<SignedInWebGuard> createState() => _SignedInWebGuardState();
}

class _SignedInWebGuardState extends State<SignedInWebGuard> {
  late final bool _web = AppPlatform.isWeb;

  @override
  void initState() {
    super.initState();
    if (_web) setLeaveWarning(true);
  }

  @override
  void dispose() {
    if (_web) setLeaveWarning(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_web, child: widget.child);
}
