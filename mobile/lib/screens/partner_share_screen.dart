import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/record_title.dart';
import '../models/attachment_models.dart';
import '../models/models.dart';
import '../models/partner_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/tijori_ui.dart';

/// What the customer chose to share from one category: fields and files of
/// their own records, and new files (saved to the vault before sharing).
class PartnerShareSelection {
  PartnerShareSelection({required this.category});

  final String category;

  /// record id -> the record, chosen field keys and chosen attachments.
  final Map<String, Record> records = {};
  final Map<String, Set<String>> fields = {};
  final Map<String, List<AttachmentItem>> files = {};
  final List<PickedAttachment> newFiles = [];

  int get count =>
      fields.values.fold<int>(0, (n, s) => n + s.length) +
      files.values.fold<int>(0, (n, s) => n + s.length) +
      newFiles.length;

  void discard() {
    for (final f in newFiles) {
      f.discard();
    }
  }
}

/// "Record title – field", unique and at most 80 characters.
String _fieldLabel(String title, String field, Set<String> used) {
  var base = title.isEmpty ? field : '$title – $field';
  if (base.length > 80) base = base.substring(0, 80);
  var label = base;
  for (var n = 2; used.contains(label); n++) {
    final suffix = ' ($n)';
    label = base.length + suffix.length > 80
        ? '${base.substring(0, 80 - suffix.length)}$suffix'
        : '$base$suffix';
  }
  used.add(label);
  return label;
}

/// Opens what [sel] holds on this phone, ready for
/// [AppState.shareWithPartner]. New files are saved to the vault first, in
/// a new record named after [item]'s sub-type (record titles aren't
/// encrypted, so the firm's item name, sealed to this phone, isn't used).
Future<(Map<String, String>, List<PartnerShareFileInput>)> openPartnerShare(
    AppState state, PartnerShareSelection sel,
    {PartnerRequestItem? item}) async {
  final fields = <String, String>{};
  final used = <String>{};
  final files = <PartnerShareFileInput>[];
  for (final r in sel.records.values) {
    for (final key in sel.fields[r.id] ?? const <String>{}) {
      final value = await state.readRecordField(r, key);
      if (value == null) throw StateError("Couldn't open $key");
      fields[_fieldLabel(r.title, key, used)] = value;
    }
    for (final a in sel.files[r.id] ?? const <AttachmentItem>[]) {
      files.add(PartnerShareFileInput(
        name: a.name,
        mimeType: a.mimeType,
        kind: a.kind,
        bytes: await state.downloadAttachment(a),
      ));
    }
  }
  if (sel.newFiles.isNotEmpty) {
    final record = await state.createRecord(
      categoryId: sel.category,
      subtype: item?.subtype ?? '',
      title: (item?.subtype.isNotEmpty ?? false)
          ? item!.subtype
          : state.categoryName(sel.category),
      fieldValues: const {},
    );
    for (final f in sel.newFiles) {
      await state.uploadAttachment(
        recordId: record.id,
        bytes: f.bytes,
        fileName: f.name,
        mimeType: f.mimeType,
        kind: f.kind,
      );
      files.add(PartnerShareFileInput(
          name: f.name, mimeType: f.mimeType, kind: f.kind, bytes: f.bytes));
    }
  }
  return (fields, files);
}

/// Asks before using a firm's changed key; saves it when the customer
/// agrees. Returns true when accepted.
Future<bool> confirmFirmKeyChange(
    BuildContext context, String partnerName, FirmKey key) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text("$partnerName's key has changed"),
      content: Text(
        'The key this phone used to share with $partnerName is '
        'different now. Firms change keys only rarely. Continue only if '
        '$partnerName told you they changed it; if not, contact '
        'them or Tijori first.',
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Use the new key')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  await context.read<AppState>().acceptFirmKey(key);
  return true;
}

/// Share documents with a connected firm (ADR-017 slice 3), on its own or
/// to answer items of a firm's request.
///
/// The phone opens the chosen details and files and encrypts a fresh copy
/// to the firm's key (pinned on this phone), so the firm never gets a key
/// to the vault. Returns true when something was shared.
///
/// With [selectOnly] it only lets the customer pick from their records in
/// [item]'s category and returns a [PartnerShareSelection] (nothing is
/// sent); the request review screen shares it.
class PartnerShareScreen extends StatefulWidget {
  const PartnerShareScreen({
    super.key,
    required this.partnerId,
    required this.partnerName,
    required this.categories,
    this.request,
    this.item,
    this.selectOnly = false,
  });

  final String partnerId;
  final String partnerName;

  /// The firm's categories; only records in these can be shared.
  final List<String> categories;

  /// Answering this request item (its category is then fixed).
  final PartnerRequestInfo? request;
  final PartnerRequestItem? item;
  final bool selectOnly;

  @override
  State<PartnerShareScreen> createState() => _PartnerShareScreenState();
}

class _PartnerShareScreenState extends State<PartnerShareScreen> {
  FirmKey? _key;
  FirmKeyCheck? _check;
  String? _error;
  late PartnerShareSelection _sel = PartnerShareSelection(
      category: widget.item?.category ?? widget.categories.first);
  late String _purpose = widget.request?.purpose ?? 'other';
  int _days = 30;
  final _note = TextEditingController();
  final Map<String, List<AttachmentItem>> _attachments = {};
  bool _sharing = false;
  bool _handedOver = false;

  String get _category => _sel.category;

  @override
  void initState() {
    super.initState();
    if (widget.selectOnly) {
      _check = FirmKeyCheck.ready; // the review screen checks the key
    } else {
      _loadKey();
    }
  }

  @override
  void dispose() {
    _note.dispose();
    if (!_handedOver) _sel.discard();
    super.dispose();
  }

  Future<void> _loadKey() async {
    final state = context.read<AppState>();
    try {
      final key = await state.loadFirmKey(widget.partnerId);
      final check = await state.checkFirmKey(key);
      if (mounted) {
        setState(() {
          _key = key;
          _check = check;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't check ${widget.partnerName}. Try again.");
      }
    }
  }

  Future<void> _acceptNewKey() async {
    if (_key == null) return;
    if (await confirmFirmKeyChange(context, widget.partnerName, _key!) &&
        mounted) {
      setState(() => _check = FirmKeyCheck.ready);
    }
  }

  List<Record> _records(AppState state) => [
        for (final r in state.recordsForCategory(_category))
          if (r.ownerUserId.isEmpty || r.ownerUserId == state.userId) r,
      ];

  int get _chosenCount => _sel.count;

  Future<void> _loadFiles(Record r) async {
    if (_attachments.containsKey(r.id)) return;
    try {
      final items =
          await context.read<AppState>().loadAttachments(r.id, record: r);
      if (mounted) setState(() => _attachments[r.id] = items);
    } catch (_) {
      if (mounted) setState(() => _attachments[r.id] = const []);
    }
  }

  Future<void> _pickNewFile() async {
    final picked = await pickAttachment(context, title: 'Upload a new file');
    if (picked != null && mounted) setState(() => _sel.newFiles.add(picked));
  }

  static String _day(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]} ${l.year}';
  }

  Future<void> _review() async {
    final until = _day(DateTime.now().add(Duration(days: _days)));
    final purpose = partnerPurposes[_purpose] ?? _purpose;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('partner-share-review'),
        title: Text('Share with ${widget.partnerName}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$_chosenCount item${_chosenCount == 1 ? '' : 's'} · '
                '$_days days',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            // Recorded with the share (ADR-015): the wording is fixed.
            Text(partnerShareNoticeFor(widget.partnerName, purpose, until)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Share')),
        ],
      ),
    );
    if (ok == true) await _share();
  }

  Future<void> _share() async {
    final state = context.read<AppState>();
    setState(() => _sharing = true);
    try {
      final (fields, files) =
          await openPartnerShare(state, _sel, item: widget.item);
      await state.shareWithPartner(
        firmKey: _key!,
        category: _category,
        purpose: _purpose,
        accessDays: _days,
        fields: fields,
        files: files,
        note: _note.text,
        requestId: widget.request?.id,
        requestItemIds: widget.item == null ? const [] : [widget.item!.id],
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sharing = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Couldn't share. Nothing was sent; try again.")));
    }
  }

  void _toggleField(Record r, String key, bool on) => setState(() {
        _sel.records[r.id] = r;
        final set = _sel.fields.putIfAbsent(r.id, () => {});
        on ? set.add(key) : set.remove(key);
      });

  void _toggleFile(Record r, AttachmentItem a, bool on) => setState(() {
        _sel.records[r.id] = r;
        final list = _sel.files.putIfAbsent(r.id, () => []);
        list.removeWhere((x) => x.id == a.id);
        if (on) list.add(a);
      });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.selectOnly
              ? 'Choose from your records'
              : 'Share with ${widget.partnerName}')),
      body: _error != null
          ? Center(child: Text(_error!))
          : _check == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 40),
                  children: [
                    ContentWidth(max: 760, child: _body(state)),
                  ],
                ),
    );
  }

  Widget _body(AppState state) {
    if (_check == FirmKeyCheck.notReady) {
      return Surface(
        key: const ValueKey('firm-not-ready'),
        child: Text(
          "${widget.partnerName} can't receive shared documents yet. They "
          'need to finish setting up with Tijori first.',
        ),
      );
    }
    if (_check == FirmKeyCheck.changed) {
      return Surface(
        key: const ValueKey('firm-key-changed'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("${widget.partnerName}'s key has changed",
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text("Nothing will be shared until you check it."),
            const SizedBox(height: 10),
            OutlinedButton(
                onPressed: _acceptNewKey, child: const Text('Review the change')),
          ],
        ),
      );
    }
    final records = _records(state);
    final item = widget.item;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.selectOnly
              ? 'Tick the details and files to send. Nothing is sent until '
                  'you submit your response.'
              : 'Choose what to share. It is encrypted on this phone so only '
                  'this firm can open it.',
          style: const TextStyle(color: TijoriTheme.muted, height: 1.4),
        ),
        const SizedBox(height: 14),
        if (item != null)
          Surface(
            child: Text('${widget.partnerName} asked for: ${item.name}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          )
        else
          DropdownButtonFormField<String>(
            key: const ValueKey('share-category'),
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in widget.categories)
                DropdownMenuItem(value: c, child: Text(state.categoryName(c))),
            ],
            onChanged: (v) => setState(() {
              if (v == null || v == _category) return;
              _sel.discard();
              _sel = PartnerShareSelection(category: v);
            }),
          ),
        const SizedBox(height: 14),
        if (records.isEmpty)
          const Surface(child: Text('No records in this category yet.'))
        else
          for (final r in records)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ExpansionTile(
                key: ValueKey('share-record-${r.id}'),
                title: Text(recordTitle(r, categoryName: state.categoryName(r.category))),
                subtitle: r.subtype.isEmpty ? null : Text(r.subtype),
                onExpansionChanged: (open) {
                  if (open) _loadFiles(r);
                },
                children: [
                  for (final f in r.fields)
                    CheckboxListTile(
                      dense: true,
                      title: Text(f.fieldKey),
                      value: _sel.fields[r.id]?.contains(f.fieldKey) ?? false,
                      onChanged: (on) => _toggleField(r, f.fieldKey, on == true),
                    ),
                  for (final a in _attachments[r.id] ?? const <AttachmentItem>[])
                    CheckboxListTile(
                      dense: true,
                      secondary: const Icon(Icons.attach_file),
                      title: Text(a.name),
                      value: _sel.files[r.id]?.any((x) => x.id == a.id) ?? false,
                      onChanged: (on) => _toggleFile(r, a, on == true),
                    ),
                ],
              ),
            ),
        if (widget.selectOnly) ...[
          const SizedBox(height: 14),
          FilledButton(
            key: const ValueKey('share-select-done'),
            onPressed: _chosenCount == 0
                ? null
                : () {
                    _handedOver = true;
                    Navigator.pop(context, _sel);
                  },
            child: Text(_chosenCount == 0
                ? 'Choose something to send'
                : 'Use these ($_chosenCount)'),
          ),
        ] else
          ..._shareControls(item),
      ],
    );
  }

  List<Widget> _shareControls(PartnerRequestItem? item) => [
        if (item != null) ...[
          const SizedBox(height: 6),
          for (final f in _sel.newFiles)
            ListTile(
              dense: true,
              leading: const Icon(Icons.upload_file),
              title: Text(f.name),
              subtitle: const Text('Saved to your vault, then shared'),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  _sel.newFiles.remove(f);
                  f.discard();
                }),
              ),
            ),
          OutlinedButton.icon(
            onPressed: _pickNewFile,
            icon: const Icon(Icons.upload_file),
            label: const Text('Upload a new file'),
          ),
        ],
        const SizedBox(height: 18),
        DropdownButtonFormField<String>(
          key: const ValueKey('share-purpose'),
          initialValue: _purpose,
          decoration: const InputDecoration(labelText: 'Why you are sharing'),
          items: [
            for (final e in partnerPurposes.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(e.value[0].toUpperCase() + e.value.substring(1)),
              ),
          ],
          onChanged: widget.request == null
              ? (v) => setState(() => _purpose = v ?? _purpose)
              : null,
        ),
        const SizedBox(height: 14),
        const Text('How long they can open it',
            style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        SegmentedButton<int>(
          key: const ValueKey('share-days'),
          segments: [
            for (final d in partnerShareDays)
              ButtonSegment(value: d, label: Text('$d days')),
          ],
          selected: {_days},
          onSelectionChanged: (s) => setState(() => _days = s.first),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _note,
          maxLength: 500,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Note to the firm (optional)',
            helperText: 'Encrypted: only the firm can read it.',
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          key: const ValueKey('share-review-button'),
          onPressed: _chosenCount == 0 || _sharing ? null : _review,
          child: _sharing
              ? const SizedBox(
                  height: 18, width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_chosenCount == 0
                  ? 'Choose something to share'
                  : 'Review and share ($_chosenCount)'),
        ),
      ];
}
