import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../models/record_link_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'edit_record_screen.dart';
import '../widgets/connected_information_section.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/attachments_section.dart';
import '../widgets/flow_widgets.dart';
import '../widgets/readiness_widgets.dart';
import '../widgets/record_form.dart';
import '../widgets/share_widgets.dart';

/// Shows a record's decrypted fields (decryption happens on-device).
class RecordDetailScreen extends StatefulWidget {
  const RecordDetailScreen({
    super.key,
    required this.record,
  });

  final Record record;

  @override
  State<RecordDetailScreen> createState() =>
      _RecordDetailScreenState();
}

class _RecordDetailScreenState
    extends State<RecordDetailScreen> {
  Map<String, String>? _decrypted;
  late Record _record = widget.record;

  @override
  void initState() {
    super.initState();
    _decrypt();
  }

  Future<void> _edit() async {
    final values = _decrypted;
    if (values == null) return;
    final result = await Navigator.of(context).push<RecordEditResult>(
      MaterialPageRoute(
        builder: (_) => EditRecordScreen(record: _record, values: values),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _record = result.record;
      _decrypted = null;
    });
    await _decrypt();
  }

  Future<void> _decrypt() async {
    final Map<String, String> values;
    try {
      values = await context.read<AppState>().decryptRecord(_record);
    } on StateError {
      // This device doesn't hold the account's keys.
      if (mounted) setState(() => _decrypted = const {});
      return;
    }

    if (mounted) {
      setState(() {
        _decrypted = values;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _record;
    final state = context.watch<AppState>();

    return Scaffold(
      appBar: AppBar(
        title: Text(r.title.isEmpty ? state.categoryName(r.category) : r.title),
        actions: [
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _decrypted == null ? null : _edit,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Pill(text: state.categoryName(r.category)),
              if (r.subtype.isNotEmpty) _Pill(text: r.subtype),
              const _Pill(
                text: 'encrypted',
                tone: _Tone.blue,
              ),
            ],
          ),

          const SizedBox(height: 12),

          SharedWithBar(record: r),
          const SizedBox(height: 20),
          const Text(
            'Details (decrypted on this device)',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (_decrypted == null)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_decrypted!.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'No readable fields on this record.',
                  style: TextStyle(
                    color: TijoriTheme.muted,
                  ),
                ),
              ),
            )
          else
            RecordDetailsView(values: _decrypted!),
          const SizedBox(height: 12),

          const SizedBox(height: 26),

          RecordReadinessCard(record: r),

          const SizedBox(height: 26),

          AttachmentsSection(record: r),

          const SizedBox(height: 26),

          RecordActivitiesSection(record: r),

          const SizedBox(height: 26),

          RecordPlansSection(record: r),

          const SizedBox(height: 26),

          ConnectedInformationSection(
            record: r,
          ),

          const SizedBox(height: 30),
        ],
      ),
    );
  }
}

enum _Tone {
  neutral,
  blue,
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.text,
    this.tone = _Tone.neutral,
  });

  final String text;
  final _Tone tone;

  @override
  Widget build(BuildContext context) {
    final bg = tone == _Tone.blue
        ? const Color(0xFFE7EFFF)
        : const Color(0xFFEDF1F4);

    final fg = tone == _Tone.blue
        ? const Color(0xFF204F9E)
        : const Color(0xFF425961);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: fg,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
