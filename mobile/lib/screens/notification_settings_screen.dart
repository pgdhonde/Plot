import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/reminder_service.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/simple_time_picker.dart';

/// Reminder settings: phone reminders (scheduled on this device) and the
/// daily email summary (sent by the server, counts only).
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  bool? _phone;
  bool? _titles;
  bool? _email;
  (int, int) _time = (9, 0);
  int _leadDays = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final phone = await state.reminders.enabled;
    final titles = await state.reminders.showTitles;
    final time = await state.reminders.defaultTime;
    final lead = await state.reminders.leadDays;
    bool? email;
    try {
      email = await state.loadEmailSummaryPreference();
    } catch (_) {
      email = null;
    }
    if (!mounted) return;
    setState(() {
      _phone = phone;
      _titles = titles;
      _email = email;
      _time = time;
      _leadDays = lead;
    });
  }

  Future<void> _setPhone(bool value) async {
    final state = context.read<AppState>();
    final result = await state.reminders.setEnabled(value);
    await state.syncReminders();
    if (!mounted) return;
    setState(() => _phone = result);
    if (value && !result) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Notifications are blocked. Allow them for Tijori in your '
            "phone's settings.",
          ),
        ),
      );
    }
  }

  Future<void> _setTitles(bool value) async {
    final state = context.read<AppState>();
    await state.reminders.setShowTitles(value);
    await state.syncReminders();
    if (mounted) setState(() => _titles = value);
  }

  Future<void> _pickTime() async {
    final picked = await showSimpleTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _time.$1, minute: _time.$2),
      title: 'Usual reminder time',
    );
    if (picked == null || !mounted) return;
    final state = context.read<AppState>();
    await state.reminders.setDefaultTime(picked.hour, picked.minute);
    await state.syncReminders();
    if (mounted) setState(() => _time = (picked.hour, picked.minute));
  }

  Future<void> _setLeadDays(int? days) async {
    if (days == null) return;
    final state = context.read<AppState>();
    await state.reminders.setLeadDays(days);
    await state.syncReminders();
    if (mounted) setState(() => _leadDays = days);
  }

  String get _timeText =>
      friendlyTime(TimeOfDay(hour: _time.$1, minute: _time.$2));

  static String _leadText(int days) => switch (days) {
        0 => 'On the due date only',
        1 => '1 day before, and on the due date',
        7 => '1 week before, and on the due date',
        _ => '$days days before, and on the due date',
      };

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _testPhone() async {
    final shown = await context.read<AppState>().reminders.showTest();
    if (!shown) {
      _toast("Notifications are blocked. Allow them for Tijori in your "
          "phone's settings.");
    }
  }

  Future<void> _testEmail() async {
    try {
      final to = await context.read<AppState>().sendTestReminderEmail();
      _toast('Test email sent to $to');
    } on ApiException catch (e) {
      _toast(e.statusCode == 429
          ? 'Please wait a while before sending another test.'
          : "Couldn't send: ${e.message}");
    } catch (_) {
      _toast("Couldn't reach Tijori. Try again.");
    }
  }

  Future<void> _setEmail(bool value) async {
    try {
      final result =
          await context.read<AppState>().setEmailSummaryPreference(value);
      if (mounted) setState(() => _email = result);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final supported = context.read<AppState>().reminders.isSupported;

    return Scaffold(
      appBar: AppBar(title: const Text('Reminders')),
      body: _phone == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        value: supported && _phone!,
                        onChanged: supported ? _setPhone : null,
                        title: const Text('Phone reminders'),
                        subtitle: Text(
                          supported
                              ? 'For items in Activity with a due date.'
                              : 'Available on Android and iOS.',
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        enabled: supported && _phone!,
                        leading: const Icon(Icons.schedule),
                        title: const Text('Usual reminder time'),
                        subtitle: const Text(
                          'You can pick a different time for any single task',
                        ),
                        trailing: Text(
                          _timeText,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        onTap: _pickTime,
                      ),
                      ListTile(
                        enabled: supported && _phone!,
                        leading: const Icon(Icons.event_repeat),
                        title: const Text('Remind me'),
                        subtitle: DropdownButton<int>(
                          value: _leadDays,
                          isExpanded: true,
                          underline: const SizedBox.shrink(),
                          onChanged: supported && _phone! ? _setLeadDays : null,
                          items: [
                            for (final d in ReminderService.leadDayOptions)
                              DropdownMenuItem(
                                value: d,
                                child: Text(_leadText(d)),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        value: _titles!,
                        onChanged: supported && _phone! ? _setTitles : null,
                        title: const Text('Show what is due'),
                        subtitle: const Text(
                          'Include the task name in the notification. Turn '
                          'off to show only "Something is due".',
                        ),
                      ),
                      if (supported)
                        ListTile(
                          leading:
                              const Icon(Icons.notifications_active_outlined),
                          title: const Text('Send a test notification'),
                          subtitle: const Text('Appears on this phone now'),
                          onTap: _testPhone,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        value: _email ?? false,
                        onChanged: _email == null ? null : _setEmail,
                        title: const Text('Daily email summary'),
                        subtitle: Text(
                          _email == null
                              ? 'Could not load this setting.'
                              : 'An email when something is overdue or due in '
                                  'the next 3 days. It only says how many — '
                                  'never what — because those details are '
                                  'encrypted.',
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.mark_email_unread_outlined),
                        title: const Text('Send me a test email'),
                        subtitle: const Text("With today's counts, right now"),
                        onTap: _testEmail,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Phone reminders are created on this phone from your '
                  'encrypted activity details; nothing extra is sent to '
                  'Tijori.',
                  style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
                ),
              ],
            ),
    );
  }
}
