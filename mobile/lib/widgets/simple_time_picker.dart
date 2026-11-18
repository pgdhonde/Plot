import 'package:flutter/material.dart';

/// "9:00 AM".
String friendlyTime(TimeOfDay t) {
  final hour = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
  final minute = t.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${t.period == DayPeriod.am ? 'AM' : 'PM'}';
}

/// Common times, one tap each.
const quickTimes = [
  ('Morning', TimeOfDay(hour: 9, minute: 0)),
  ('Noon', TimeOfDay(hour: 12, minute: 0)),
  ('Afternoon', TimeOfDay(hour: 15, minute: 0)),
  ('Evening', TimeOfDay(hour: 18, minute: 0)),
  ('Night', TimeOfDay(hour: 21, minute: 0)),
];

/// A plain time picker: quick choices, or hour / minute / AM-PM dropdowns.
/// Replaces the clock dial, which people found confusing.
Future<TimeOfDay?> showSimpleTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  required String title,
}) =>
    showDialog<TimeOfDay>(
      context: context,
      builder: (_) => SimpleTimePickerDialog(initial: initialTime, title: title),
    );

class SimpleTimePickerDialog extends StatefulWidget {
  const SimpleTimePickerDialog({
    super.key,
    required this.initial,
    required this.title,
  });

  final TimeOfDay initial;
  final String title;

  @override
  State<SimpleTimePickerDialog> createState() => _SimpleTimePickerDialogState();
}

class _SimpleTimePickerDialogState extends State<SimpleTimePickerDialog> {
  late TimeOfDay _time = widget.initial;

  int get _hour12 => _time.hourOfPeriod == 0 ? 12 : _time.hourOfPeriod;
  bool get _pm => _time.period == DayPeriod.pm;

  void _set({int? hour12, int? minute, bool? pm}) {
    final h = (hour12 ?? _hour12) % 12 + ((pm ?? _pm) ? 12 : 0);
    setState(() => _time = TimeOfDay(hour: h, minute: minute ?? _time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final minutes = {
      for (var m = 0; m < 60; m += 5) m,
      _time.minute,
    }.toList()
      ..sort();
    InputDecoration box(String label) => InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        );
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (name, t) in quickTimes)
                  ChoiceChip(
                    label: Text('$name · ${friendlyTime(t)}'),
                    selected: _time == t,
                    onSelected: (_) => setState(() => _time = t),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text('Or choose a time',
                style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    key: const ValueKey('hour'),
                    // ignore: deprecated_member_use
                    value: _hour12,
                    decoration: box('Hour'),
                    items: [
                      for (var h = 1; h <= 12; h++)
                        DropdownMenuItem(value: h, child: Text('$h')),
                    ],
                    onChanged: (v) => _set(hour12: v),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    key: const ValueKey('minute'),
                    // ignore: deprecated_member_use
                    value: _time.minute,
                    decoration: box('Minute'),
                    items: [
                      for (final m in minutes)
                        DropdownMenuItem(
                            value: m,
                            child: Text(m.toString().padLeft(2, '0'))),
                    ],
                    onChanged: (v) => _set(minute: v),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<bool>(
                    key: const ValueKey('ampm'),
                    // ignore: deprecated_member_use
                    value: _pm,
                    decoration: box('AM / PM'),
                    items: const [
                      DropdownMenuItem(value: false, child: Text('AM')),
                      DropdownMenuItem(value: true, child: Text('PM')),
                    ],
                    onChanged: (v) => _set(pm: v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Reminder at ${friendlyTime(_time)}',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _time),
          child: const Text('Done'),
        ),
      ],
    );
  }
}
