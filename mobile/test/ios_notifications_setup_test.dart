import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/reminder_service.dart';

/// Guards the iOS reminder / push setup that can't be exercised on this
/// machine: a bad edit here only shows up as silent alarms on an iPhone.
void main() {
  test('alarm sound is bundled and under the 30 s iOS limit', () {
    final file = File('ios/Runner/$iosAlarmSound');
    expect(file.existsSync(), isTrue);
    final bytes = ByteData.sublistView(file.readAsBytesSync());
    // RIFF/WAVE header: byte rate at 28, data size at 40.
    final byteRate = bytes.getUint32(28, Endian.little);
    final dataSize = bytes.getUint32(40, Endian.little);
    expect(dataSize / byteRate, lessThan(30));

    final project =
        File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(project, contains('$iosAlarmSound in Resources'));
  });

  test('push and time-sensitive capabilities are declared', () {
    final project =
        File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(
      'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;'
          .allMatches(project)
          .length,
      3, // Debug, Release, Profile
    );
    expect(project, isNot(contains('IPHONEOS_DEPLOYMENT_TARGET = 13.0')));

    final entitlements =
        File('ios/Runner/Runner.entitlements').readAsStringSync();
    expect(entitlements, contains('aps-environment'));
    expect(entitlements,
        contains('com.apple.developer.usernotifications.time-sensitive'));

    final info = File('ios/Runner/Info.plist').readAsStringSync();
    expect(info, contains('<string>remote-notification</string>'));

    final delegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    expect(delegate, contains('setPluginRegistrantCallback'));
    expect(delegate, contains('UNUserNotificationCenter.current().delegate'));
  });
}
