import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/reminder_service.dart';

void main() {
  test('alarm details survive the trip through the notification', () {
    const alarm = AlarmPayload(
      notificationId: 7,
      title: 'Renew home insurance',
      body: 'Mumbai flat',
    );
    final back = AlarmPayload.tryParse(alarm.encode())!;
    expect(back.notificationId, 7);
    expect(back.title, 'Renew home insurance');
    expect(back.body, 'Mumbai flat');
  });

  test('ordinary reminders are not mistaken for alarms', () {
    expect(AlarmPayload.tryParse('activity-id-123'), isNull);
    expect(AlarmPayload.tryParse('{"title":"x"}'), isNull);
    expect(AlarmPayload.tryParse(null), isNull);
    expect(AlarmPayload.tryParse('{broken'), isNull);
  });

  test('snoozed alarms use ids that re-syncing leaves alone', () {
    const alarm = AlarmPayload(notificationId: 3, title: 't', body: 'b');
    final snoozed = alarm.withId(alarmSnoozeIdBase + 42);
    expect(snoozed.notificationId, greaterThanOrEqualTo(alarmSnoozeIdBase));
    expect(snoozed.title, 't');
  });
}
