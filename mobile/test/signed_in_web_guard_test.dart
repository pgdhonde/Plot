// The browser's back button never leaves Tijori while signed in on the web,
// and leaving the page asks first (ADR-008: the web sign-in lives only in
// the open page). The apps are unchanged.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/leave_warning.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/widgets/signed_in_web_guard.dart';

void main() {
  late List<bool> warnings;
  late List<String> systemCalls;

  setUp(() {
    warnings = [];
    debugLeaveWarning = warnings.add;
    systemCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      systemCalls.add(call.method);
      return null;
    });
  });

  tearDown(() {
    AppPlatform.debugIsWeb = null;
    debugLeaveWarning = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pumpSignedIn(WidgetTester tester, {required bool signedIn}) =>
      tester.pumpWidget(MaterialApp(
        home: signedIn
            ? const SignedInWebGuard(child: Scaffold(body: Text('Home')))
            : const Scaffold(body: Text('Sign in')),
      ));

  Future<void> pushRecord(WidgetTester tester) async {
    Navigator.of(tester.element(find.text('Home'))).push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Record'))));
    await tester.pumpAndSettle();
  }

  Future<void> pressBrowserBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('on the web, back goes through Tijori but never leaves it',
      (tester) async {
    AppPlatform.debugIsWeb = true;
    await pumpSignedIn(tester, signedIn: true);
    await pushRecord(tester);

    await pressBrowserBack(tester); // the record page closes
    expect(find.text('Record'), findsNothing);
    expect(find.text('Home'), findsOneWidget);

    await pressBrowserBack(tester); // the main screen stays
    await pressBrowserBack(tester);
    expect(find.text('Home'), findsOneWidget);
    expect(systemCalls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('on the web, leaving asks first only while signed in',
      (tester) async {
    AppPlatform.debugIsWeb = true;
    await pumpSignedIn(tester, signedIn: true);
    expect(warnings, [true]);

    await pumpSignedIn(tester, signedIn: false); // signed out
    expect(warnings, [true, false]);
  });

  testWidgets('the apps are unchanged: back on the main screen closes the app',
      (tester) async {
    AppPlatform.debugIsWeb = false;
    await pumpSignedIn(tester, signedIn: true);
    await pressBrowserBack(tester);
    expect(systemCalls, contains('SystemNavigator.pop'));

    await pumpSignedIn(tester, signedIn: false);
    expect(warnings, isEmpty); // never asked in the apps
  });
}
