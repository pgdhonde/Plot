import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/attachment_models.dart';
import '../models/models.dart';
import '../models/plan_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/grace_widgets.dart';
import 'download_data_screen.dart';

/// During the grace period, the family owner picks which records (and, on a
/// plan with storage, which documents) to keep (ADR-018 phase 3). Only
/// categories the plan includes, up to its limits; the server checks again.
/// Titles come from this device's copy; the server only sees ids.
class KeepRecordsScreen extends StatefulWidget {
  const KeepRecordsScreen({super.key});

  @override
  State<KeepRecordsScreen> createState() => _KeepRecordsScreenState();
}

class _KeepRecordsScreenState extends State<KeepRecordsScreen> {
  GraceView? _view;
  Object? _error;
  bool _saving = false;
  final Map<String, Record> _records = {};
  final Map<String, AttachmentItem> _files = {};
  final Set<String> _keepRecords = {};
  final Set<String> _keepFiles = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    try {
      final view = await state.loadGrace();
      for (final familyId in {for (final r in view.records) r.familyId}) {
        for (final r in await state.recordsInFamily(familyId)) {
          _records[r.id] = r;
        }
      }
      // File names are sealed; open them here only when files can be kept.
      if (view.storageBytes > 0) {
        for (final recordId in {for (final f in view.files) f.recordId}) {
          try {
            for (final f in await state.loadAttachments(recordId,
                record: _records[recordId])) {
              _files[f.id] = f;
            }
          } catch (_) {
            // Shown as "Document" without a name.
          }
        }
      }
      _apply(view);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _apply(GraceView view) {
    if (!mounted) return;
    setState(() {
      _view = view;
      _keepRecords
        ..clear()
        ..addAll([for (final r in view.records) if (r.kept) r.id]);
      _keepFiles
        ..clear()
        ..addAll([for (final f in view.files) if (f.kept) f.id]);
    });
  }

  String _label(AppState state, GraceItem item) {
    final r = _records[item.id];
    if (r == null || r.title.isEmpty) return state.categoryName(item.category);
    return r.title;
  }

  void _toggleRecord(GraceItem item, bool on) {
    final view = _view!;
    final limit = view.recordsPerCategory;
    if (on && limit != null) {
      final taken = view.records
          .where((r) =>
              r.familyId == item.familyId &&
              r.category == item.category &&
              _keepRecords.contains(r.id))
          .length;
      if (taken >= limit) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('${planById(view.planId).name} keeps up to $limit '
                'records in each category. Untick one first.')));
        return;
      }
    }
    setState(() {
      if (on) {
        _keepRecords.add(item.id);
      } else {
        _keepRecords.remove(item.id);
        // Its documents go with it.
        _keepFiles.removeWhere(
            (f) => view.files.any((x) => x.id == f && x.recordId == item.id));
      }
    });
  }

  int get _keptFileBytes => [
        for (final f in _view!.files)
          if (_keepFiles.contains(f.id)) f.sizeBytes
      ].fold(0, (a, b) => a + b);

  void _toggleFile(GraceItem file, bool on) {
    if (on && _keptFileBytes + file.sizeBytes > _view!.storageBytes) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('That would be more than your plan\'s storage. '
              'Untick another document first.')));
      return;
    }
    setState(() => on ? _keepFiles.add(file.id) : _keepFiles.remove(file.id));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final view = await context
          .read<AppState>()
          .saveKeepChoices(_keepRecords, _keepFiles);
      _apply(view);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Saved. The list shows what will be kept.')));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Couldn't save. Check your connection and try again.")));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final view = _view;
    return Scaffold(
      appBar: AppBar(title: const Text('Choose what to keep')),
      bottomNavigationBar: view == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton(
                  key: const ValueKey('keep-save'),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save my choice'),
                ),
              ),
            ),
      body: _error != null
          ? _Message(
              _error is ApiException && (_error as ApiException).statusCode == 409
                  ? 'Nothing is waiting to be deleted.'
                  : "Couldn't load your records. Check your connection and "
                      'try again.')
          : view == null
              ? const Center(child: CircularProgressIndicator())
              : _body(state, view),
    );
  }

  Widget _body(AppState state, GraceView view) {
    final plan = planById(view.planId);
    final families = {for (final f in state.families) f.id: f.name};
    final familyIds = [
      for (final id in {for (final r in view.records) r.familyId}) id
    ];
    final limit = view.recordsPerCategory;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Text(
          'Anything not kept is permanently deleted on '
          '${graceDate(view.endsAt)}. ${plan.name} keeps '
          '${limit == null ? 'every record' : 'up to $limit records'} in '
          '${plan.categoriesLabel}. If you tick fewer, the oldest fill the '
          'rest.',
          style: const TextStyle(height: 1.35),
        ),
        const SizedBox(height: 6),
        TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const DownloadDataScreen())),
          icon: const Icon(Icons.download_outlined, size: 18),
          label: const Text('Download my data first'),
        ),
        for (final familyId in familyIds) ...[
          if (familyIds.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 4),
              child: Text('${families[familyId] ?? ''} family',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16)),
            ),
          ..._family(state, view, familyId),
        ],
        const SizedBox(height: 14),
        _filesSection(view, plan),
      ],
    );
  }

  List<Widget> _family(AppState state, GraceView view, String familyId) {
    final byCategory = <String, List<GraceItem>>{};
    for (final r in view.records.where((r) => r.familyId == familyId)) {
      byCategory.putIfAbsent(r.category, () => []).add(r);
    }
    final keepable = [
      for (final e in byCategory.entries)
        if (e.value.first.keepable) e
    ];
    final notIncluded = [
      for (final e in byCategory.entries)
        if (!e.value.first.keepable) e
    ];
    return [
      for (final e in keepable) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 2),
          child: Text(state.categoryName(e.key),
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
        for (final item in e.value)
          CheckboxListTile(
            key: ValueKey('keep-${item.id}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _keepRecords.contains(item.id),
            title: Text(_label(state, item)),
            onChanged: (on) => _toggleRecord(item, on ?? false),
          ),
      ],
      if (notIncluded.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(
          "Not included in ${planById(view.planId).name}: these can't be "
          'kept and will be deleted.',
          style: const TextStyle(color: TijoriTheme.muted),
        ),
        for (final e in notIncluded)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: const Icon(Icons.remove_circle_outline, size: 20),
            title: Text(state.categoryName(e.key)),
            trailing: Text(
                '${e.value.length} record${e.value.length == 1 ? '' : 's'}'),
          ),
      ],
    ];
  }

  Widget _filesSection(GraceView view, PlanSpec plan) {
    if (view.files.isEmpty) return const SizedBox.shrink();
    if (view.storageBytes <= 0) {
      return _Note(
        '${plan.name} doesn\'t include document storage, so all '
        '${view.files.length} uploaded document'
        '${view.files.length == 1 ? '' : 's'} will be deleted, including '
        'those on records you keep. Download your data to keep a copy.',
      );
    }
    final onKept = [
      for (final f in view.files)
        if (_keepRecords.contains(f.recordId)) f
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Documents (${_mb(_keptFileBytes)} of ${_mb(view.storageBytes)})',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 4),
        const Text(
            'Only documents on records you keep can be kept. Documents on '
            'other records are deleted with them.',
            style: TextStyle(color: TijoriTheme.muted)),
        for (final f in onKept)
          CheckboxListTile(
            key: ValueKey('keep-file-${f.id}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _keepFiles.contains(f.id),
            title: Text(_files[f.id]?.name ?? 'Document'),
            subtitle: Text(_mb(f.sizeBytes)),
            onChanged: (on) => _toggleFile(f, on ?? false),
          ),
      ],
    );
  }
}

String _mb(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF8E7),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(text, style: const TextStyle(height: 1.35)),
      );
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(text, textAlign: TextAlign.center),
        ),
      );
}
