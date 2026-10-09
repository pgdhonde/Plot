import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/reminder_service.dart';

/// Full-screen page for a ringing alarm, shown when the alarm opens the app
/// (e.g. over the lock screen). It shows only what the notification already
/// shows, so it works before sign-in.
class AlarmScreen extends StatelessWidget {
  const AlarmScreen({
    super.key,
    required this.alarm,
    required this.reminders,
  });

  final AlarmPayload alarm;
  final ReminderService reminders;

  Future<void> _close(BuildContext context, {required bool snooze}) async {
    final navigator = Navigator.of(context);
    await reminders.dismiss(alarm);
    if (snooze) await reminders.snooze(alarm);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(
      backgroundColor: const Color(0xFF12336B),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              const Spacer(),
              const Icon(Icons.alarm, size: 72, color: Colors.white),
              const SizedBox(height: 16),
              Text(
                DateFormat('h:mm a').format(now),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 48,
                  fontWeight: FontWeight.w300,
                ),
              ),
              Text(
                DateFormat('EEEE, d MMMM').format(now),
                style: const TextStyle(color: Color(0xFFD0E0FF)),
              ),
              const SizedBox(height: 32),
              Text(
                alarm.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                alarm.body,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFFD0E0FF), fontSize: 16),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                        minimumSize: const Size.fromHeight(56),
                      ),
                      onPressed: () => _close(context, snooze: true),
                      child: const Text('Snooze $snoozeMinutes min'),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF12336B),
                        minimumSize: const Size.fromHeight(56),
                      ),
                      onPressed: () => _close(context, snooze: false),
                      child: const Text('Dismiss'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
