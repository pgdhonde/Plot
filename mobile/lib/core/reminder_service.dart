import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../models/activity_models.dart';

/// Phone reminders for Activity items, scheduled on this device.
///
/// Titles are decrypted on the phone, so they can appear in the notification
/// without ever reaching a server. Each open item with a due date gets a
/// reminder at 9 AM the day before and at 9 AM on the day.
///
/// Android and iOS only; elsewhere every call is a no-op.
class ReminderService {
  ReminderService({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static const _kEnabled = 'reminders.enabled';
  static const _kShowTitles = 'reminders.show_titles';
  static const _kTime = 'reminders.time';
  static const _kLeadDays = 'reminders.lead_days';

  /// Defaults: 9:00 AM, plus one reminder the day before.
  static const reminderHour = 9;
  static const defaultLeadDays = 1;

  /// "How early" choices offered in settings (days before the due date).
  static const leadDayOptions = [0, 1, 3, 7];
  // iOS keeps at most 64 pending notifications; stay under it.
  static const maxScheduled = 60;

  bool get isSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> _init() async {
    if (_ready || !isSupported) return;
    tzdata.initializeTimeZones();
    await _plugin.initialize(
      settings: _initSettings,
      onDidReceiveNotificationResponse: _onResponse,
      onDidReceiveBackgroundNotificationResponse: alarmActionInBackground,
    );
    _ready = true;
  }

  // ---------------------------------------------------------------------------
  // Alarms
  // ---------------------------------------------------------------------------

  /// Alarms the user opened by tapping (or that launched the app): the app
  /// shows a full-screen alarm page for these.
  final _alarmOpened = StreamController<AlarmPayload>.broadcast();
  Stream<AlarmPayload> get alarmOpened => _alarmOpened.stream;

  /// While Tijori is open, Android shows an alarm as a banner rather than
  /// full screen; these timers open the full-screen alarm page instead.
  final List<Timer> _inAppTimers = [];

  void _armInApp(DateTime at, AlarmPayload alarm) {
    final wait = at.difference(DateTime.now());
    if (wait.isNegative || wait > const Duration(hours: 24)) return;
    _inAppTimers.add(Timer(wait, () => _alarmOpened.add(alarm)));
  }

  void _disarmInApp() {
    for (final t in _inAppTimers) {
      t.cancel();
    }
    _inAppTimers.clear();
  }

  Future<void> _onResponse(NotificationResponse r) async {
    final alarm = AlarmPayload.tryParse(r.payload);
    if (alarm == null) return;
    if (r.actionId == alarmSnoozeAction) {
      await snooze(alarm);
    } else if (r.actionId == null) {
      _alarmOpened.add(alarm);
    }
  }

  /// If the app was just launched by an alarm (e.g. full screen on a locked
  /// phone), the alarm to show.
  Future<AlarmPayload?> launchAlarm() async {
    if (!isSupported) return null;
    await _init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    final response = details.notificationResponse;
    if (response == null || response.actionId != null) return null;
    return AlarmPayload.tryParse(response.payload);
  }

  /// Ring again in [snoozeMinutes].
  Future<void> snooze(AlarmPayload alarm) async {
    if (!isSupported) return;
    await _init();
    final at = DateTime.now().add(const Duration(minutes: snoozeMinutes));
    final snoozed = alarm.withId(
        alarmSnoozeIdBase + DateTime.now().millisecondsSinceEpoch % 10000);
    await scheduleAlarmNotification(_plugin, at, snoozed,
        exact: await canRingExactly());
    _armInApp(at, snoozed);
  }

  /// Stop a ringing alarm (from the in-app alarm page).
  Future<void> dismiss(AlarmPayload alarm) async {
    if (!isSupported) return;
    await _init();
    await _plugin.cancel(id: alarm.notificationId);
  }

  /// Alarms need two Android permissions the user may have to switch on:
  /// "Alarms & reminders" (ring at the exact minute, Android 12+) and
  /// "Full screen notifications" (open over the lock screen, Android 14+,
  /// off by default for most apps). Asks for whichever is missing — Android
  /// opens its settings page — and reports what is now allowed.
  Future<({bool exact, bool fullScreen})> ensureAlarmPermissions() async {
    if (isSupported && Platform.isIOS) {
      // iOS rings at the exact minute and has no full-screen alarms for
      // ordinary apps; only notification permission is needed.
      final allowed = await requestPermission();
      return (exact: allowed, fullScreen: allowed);
    }
    if (!isSupported || !Platform.isAndroid) {
      return (exact: false, fullScreen: false);
    }
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return (exact: false, fullScreen: false);
    await android.requestNotificationsPermission();
    if (await android.canScheduleExactNotifications() != true) {
      await android.requestExactAlarmsPermission();
    }
    // Returns straight away when already allowed; otherwise opens settings.
    final fullScreen = await android.requestFullScreenIntentPermission();
    return (
      exact: await android.canScheduleExactNotifications() ?? false,
      fullScreen: fullScreen ?? false,
    );
  }

  /// Android alarms open full screen over the lock screen; iOS ones are
  /// time-sensitive notifications with an alarm sound and buttons.
  bool get alarmsOpenFullScreen => isSupported && Platform.isAndroid;

  Future<bool> canRingExactly() async {
    if (!isSupported || !Platform.isAndroid) return false;
    await _init();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return await android?.canScheduleExactNotifications() ?? false;
  }

  // ---------------------------------------------------------------------------
  // Settings (stored on this device)
  // ---------------------------------------------------------------------------

  Future<bool> get enabled async =>
      (await _storage.read(key: _kEnabled)) != 'false';

  Future<bool> get showTitles async =>
      (await _storage.read(key: _kShowTitles)) != 'false';

  /// Default time of day for reminders.
  Future<(int, int)> get defaultTime async =>
      parseHourMinute(await _storage.read(key: _kTime)) ?? (reminderHour, 0);

  Future<void> setDefaultTime(int hour, int minute) =>
      _storage.write(key: _kTime, value: formatHourMinute(hour, minute));

  /// Extra reminder this many days before the due date (0 = none).
  Future<int> get leadDays async {
    final v = int.tryParse(await _storage.read(key: _kLeadDays) ?? '');
    return v != null && leadDayOptions.contains(v) ? v : defaultLeadDays;
  }

  Future<void> setLeadDays(int days) =>
      _storage.write(key: _kLeadDays, value: '$days');

  Future<void> setShowTitles(bool value) =>
      _storage.write(key: _kShowTitles, value: '$value');

  /// Turns reminders on (asking for permission) or off. Returns the new
  /// state: false if the user declined the permission.
  Future<bool> setEnabled(bool value) async {
    if (value && !await requestPermission()) {
      await _storage.write(key: _kEnabled, value: 'false');
      return false;
    }
    await _storage.write(key: _kEnabled, value: '$value');
    if (!value) await cancelAll();
    return value;
  }

  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    await _init();
    if (Platform.isAndroid) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.requestNotificationsPermission() ?? true;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(
            alert: true, badge: true, sound: true) ??
        false;
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      'Reminders',
      channelDescription: 'Tasks and renewals that are due',
      importance: Importance.high,
      priority: Priority.high,
      // Respects the phone's "hide sensitive content" lock-screen setting.
      visibility: NotificationVisibility.private,
    ),
    iOS: DarwinNotificationDetails(),
  );

  static const _eventDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'events',
      'Shares and inbox',
      channelDescription: 'Records shared with you and documents delivered',
      importance: Importance.high,
      priority: Priority.high,
      visibility: NotificationVisibility.private,
    ),
    iOS: DarwinNotificationDetails(),
  );
  int _eventId = 10000;

  /// Shows a pushed event while the app is open (Android only displays
  /// pushes itself when the app is in the background).
  Future<void> showEvent(String title, String body) async {
    if (!isSupported) return;
    await _init();
    await _plugin.show(
      id: _eventId++,
      title: title,
      body: body,
      notificationDetails: _eventDetails,
    );
  }

  /// Shows a reminder right now, so the user can check notifications work
  /// (permission, sound, lock screen) without waiting for 9 AM. Returns
  /// false when notifications are blocked.
  Future<bool> showTest() async {
    if (!isSupported) return false;
    await _init();
    if (!await requestPermission()) return false;
    await _plugin.show(
      id: 9999,
      title: (await showTitles)
          ? 'Due today: Renew home insurance'
          : 'Tijori: something is due today',
      body: 'This is a test. Real reminders arrive at your chosen time.',
      notificationDetails: _details,
    );
    return true;
  }

  Future<void> cancelAll() async {
    if (!isSupported) return;
    await _init();
    await _plugin.cancelAll();
  }

  // ---------------------------------------------------------------------------
  // Scheduling
  // ---------------------------------------------------------------------------

  /// Replaces all scheduled reminders with ones for [items].
  /// [recordNames] maps record id to a display name for the body.
  Future<void> sync(
    List<ActivityItem> items,
    Map<String, String> recordNames,
  ) async {
    if (!isSupported) return;
    await _init();
    // Only scheduled reminders: leave notifications already on screen and
    // snoozed alarms (their own id range) alone.
    for (final pending in await _plugin.pendingNotificationRequests()) {
      if (pending.id < alarmSnoozeIdBase) await _plugin.cancel(id: pending.id);
    }
    _disarmInApp();
    if (!await enabled) return;
    final exact = await canRingExactly();
    final titles = await showTitles;

    final now = DateTime.now();
    final (hour, minute) = await defaultTime;
    final lead = await leadDays;
    final planned = <PlannedReminder>[
      for (final item in items)
        ...planReminders(item, now, hour: hour, minute: minute, leadDays: lead),
    ]..sort((a, b) => a.at.compareTo(b.at));

    var id = 0;
    for (final r in planned.take(maxScheduled)) {
      final item = r.item;
      final name = recordNames[item.recordId] ?? '';
      final what = item.title.isEmpty ? item.kind : item.title;
      if (r.isCustom && item.alarm) {
        final alarm = AlarmPayload(
          notificationId: id++,
          title: titles ? what : 'Tijori reminder',
          body: titles && name.isNotEmpty ? name : 'Open Tijori to see it.',
        );
        await scheduleAlarmNotification(_plugin, r.at, alarm, exact: exact);
        _armInApp(r.at, alarm);
        continue;
      }
      await _plugin.zonedSchedule(
        id: id++,
        scheduledDate: tz.TZDateTime.from(r.at, tz.UTC),
        title: titles
            ? '${r.dueLabel}: $what'
            : r.isCustom
                ? 'Tijori: you have a reminder'
                : 'Tijori: something is ${r.dueLabel.toLowerCase()}',
        body: titles && name.isNotEmpty ? name : 'Open Tijori to see it.',
        notificationDetails: _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: item.id,
      );
    }
  }
}

/// One reminder to schedule for an activity.
class PlannedReminder {
  const PlannedReminder(this.item, this.at, {required this.daysBefore});

  final ActivityItem item;
  final DateTime at;

  /// 0 = on the due date; otherwise how many days early.
  final int daysBefore;

  bool get dayBefore => daysBefore > 0;

  /// -1 marks a reminder at an exact time the user picked.
  bool get isCustom => daysBefore < 0;

  String get dueLabel => switch (daysBefore) {
        < 0 => 'Reminder',
        0 => 'Due today',
        1 => 'Due tomorrow',
        _ => 'Due in $daysBefore days',
      };
}

/// Reminders for [item] that are still in the future at [now]: one on the
/// due date and, if [leadDays] > 0, one that many days earlier — at the
/// item's own time if it has one, otherwise at [hour]:[minute].
/// Done or undated items get none.
List<PlannedReminder> planReminders(
  ActivityItem item,
  DateTime now, {
  int hour = ReminderService.reminderHour,
  int minute = 0,
  int leadDays = ReminderService.defaultLeadDays,
}) {
  if (item.isDone) return const [];
  // An exact date and time chosen for this item replaces the usual ones.
  final custom = item.remindOn;
  if (custom != null) {
    return [
      if (custom.isAfter(now)) PlannedReminder(item, custom, daysBefore: -1),
    ];
  }
  final due = item.due;
  if (due == null) return const [];
  final (h, m) = parseHourMinute(item.remindAt) ?? (hour, minute);
  final onDay = DateTime(due.year, due.month, due.day, h, m);
  final early = DateTime(due.year, due.month, due.day - leadDays, h, m);
  return [
    if (leadDays > 0 && early.isAfter(now))
      PlannedReminder(item, early, daysBefore: leadDays),
    if (onDay.isAfter(now)) PlannedReminder(item, onDay, daysBefore: 0),
  ];
}

// =============================================================================
// Alarm-style reminders
// =============================================================================

const alarmSnoozeAction = 'snooze';
const alarmDismissAction = 'dismiss';
const snoozeMinutes = 10;

/// Snoozed alarms get ids from here up, so re-syncing reminders (which
/// clears lower ids) never cancels a snooze.
const alarmSnoozeIdBase = 50000;

/// iOS shows an alarm's Snooze / Dismiss buttons from this category.
const alarmCategoryId = 'tijori_alarm';

/// Bundled with the iOS app (ios/Runner/tijori_alarm.wav): iOS can't use the
/// phone's alarm tone, and custom notification sounds must be under 30 s.
const iosAlarmSound = 'tijori_alarm.wav';

final _initSettings = InitializationSettings(
  android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
  iOS: DarwinInitializationSettings(
    requestAlertPermission: false,
    requestBadgePermission: false,
    requestSoundPermission: false,
    notificationCategories: [
      DarwinNotificationCategory(
        alarmCategoryId,
        actions: [
          DarwinNotificationAction.plain(
            alarmSnoozeAction,
            'Snooze $snoozeMinutes min',
          ),
          DarwinNotificationAction.plain(
            alarmDismissAction,
            'Dismiss',
            options: const {DarwinNotificationActionOption.destructive},
          ),
        ],
      ),
    ],
  ),
);

/// What an alarm shows; travels in the notification payload.
class AlarmPayload {
  const AlarmPayload({
    required this.notificationId,
    required this.title,
    required this.body,
  });

  final int notificationId;
  final String title;
  final String body;

  String encode() => jsonEncode({
        'alarm': true,
        'id': notificationId,
        'title': title,
        'body': body,
      });

  static AlarmPayload? tryParse(String? payload) {
    if (payload == null || !payload.startsWith('{')) return null;
    try {
      final j = jsonDecode(payload) as Map<String, dynamic>;
      if (j['alarm'] != true) return null;
      return AlarmPayload(
        notificationId: j['id'] as int,
        title: j['title'] as String,
        body: j['body'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  AlarmPayload withId(int id) =>
      AlarmPayload(notificationId: id, title: title, body: body);
}

/// Android FLAG_INSISTENT: repeat the sound until the user responds.
const _flagInsistent = 4;

final _alarmDetails = NotificationDetails(
  android: AndroidNotificationDetails(
    'alarms',
    'Alarms',
    channelDescription: 'Reminders you asked to ring like an alarm',
    importance: Importance.max,
    priority: Priority.max,
    category: AndroidNotificationCategory.alarm,
    fullScreenIntent: true,
    audioAttributesUsage: AudioAttributesUsage.alarm,
    sound: const UriAndroidNotificationSound(
      'content://settings/system/alarm_alert',
    ),
    additionalFlags: Int32List.fromList([_flagInsistent]),
    visibility: NotificationVisibility.private,
    ongoing: true,
    autoCancel: false,
    actions: const [
      AndroidNotificationAction(
        alarmSnoozeAction,
        'Snooze $snoozeMinutes min',
        cancelNotification: true,
      ),
      AndroidNotificationAction(
        alarmDismissAction,
        'Dismiss',
        cancelNotification: true,
      ),
    ],
  ),
  // iOS has no full-screen alarms for ordinary apps: a time-sensitive
  // notification (breaks through Focus once the capability is enabled) with
  // its own sound and Snooze / Dismiss buttons is the closest.
  iOS: const DarwinNotificationDetails(
    interruptionLevel: InterruptionLevel.timeSensitive,
    categoryIdentifier: alarmCategoryId,
    presentSound: true,
    sound: iosAlarmSound,
  ),
);

/// Schedules an alarm-style notification. Uses Android's alarm-clock mode
/// (exact, shown in the status bar) when allowed, otherwise the closest
/// inexact delivery.
Future<void> scheduleAlarmNotification(
  FlutterLocalNotificationsPlugin plugin,
  DateTime at,
  AlarmPayload alarm, {
  required bool exact,
}) async {
  await plugin.zonedSchedule(
    id: alarm.notificationId,
    scheduledDate: tz.TZDateTime.from(at, tz.UTC),
    title: '⏰ ${alarm.title}',
    body: alarm.body,
    notificationDetails: _alarmDetails,
    androidScheduleMode: exact
        ? AndroidScheduleMode.alarmClock
        : AndroidScheduleMode.inexactAllowWhileIdle,
    payload: alarm.encode(),
  );
}

/// "Snooze" tapped while the app isn't running: Android starts a background
/// isolate just for this, so set the plugin up again and reschedule.
@pragma('vm:entry-point')
Future<void> alarmActionInBackground(NotificationResponse response) async {
  if (response.actionId != alarmSnoozeAction) return;
  final alarm = AlarmPayload.tryParse(response.payload);
  if (alarm == null) return;
  tzdata.initializeTimeZones();
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(settings: _initSettings);
  final android = plugin.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  final exact = await android?.canScheduleExactNotifications() ?? false;
  final snoozeId =
      alarmSnoozeIdBase + DateTime.now().millisecondsSinceEpoch % 10000;
  await scheduleAlarmNotification(
    plugin,
    DateTime.now().add(const Duration(minutes: snoozeMinutes)),
    alarm.withId(snoozeId),
    exact: exact,
  );
}
