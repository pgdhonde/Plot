import 'package:flutter/foundation.dart';

import 'leave_warning_stub.dart'
    if (dart.library.js_interop) 'leave_warning_web.dart' as impl;

/// Tests set this to see the warning switched on and off.
@visibleForTesting
void Function(bool on)? debugLeaveWarning;

/// Turns the browser's own "Leave site?" question on or off: asked when the
/// page is about to be left, refreshed or closed. The web sign-in lives only
/// in the open page (ADR-008), so leaving it signs out. The browser writes
/// the question itself and asks only after the person has used the page.
/// Does nothing outside the web.
void setLeaveWarning(bool on) =>
    (debugLeaveWarning ?? impl.setLeaveWarning)(on);
