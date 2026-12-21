import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/record_title.dart';
import '../core/stream_cipher.dart';
import '../models/attachment_models.dart';
import '../models/models.dart';
import '../models/partner_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/picked_upload.dart';
import '../widgets/tijori_ui.dart';

/// What the customer chose to share from one category: fields and files of
/// their own records, and new files (saved to the vault before sharing).
class PartnerShareSelection {
  PartnerShareSelection({required this.category});

  final String category;

  /// record id -> the record, its field keys and its attachments. A chosen
  /// record always goes with all of them: there is no per-detail choice.
  final Map<String, Record> records = {};
  final Map<String, Set<String>> fields = {};
  final Map<String, List<AttachmentItem>> files = {};
  final List<PickedAttachment> newFiles = [];

  /// Records chosen plus new files to upload.
  int get count => records.length + newFiles.length;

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
///
/// A file over 10 MB goes in chunks (ADR-023 Addendum A2) when the firm
/// reads them ([acceptsStream]); it is then opened piece by piece while it
/// is sent, never whole. A new file is saved to the vault the same way as
/// any attachment (in chunks where they're on), then sent from this device.
/// The largest new file to offer when sharing with a firm: 200 MB where
/// files go in chunks and the firm reads them (ADR-023 Addendum A2), else
/// 10 MB.
int newShareFileMaxBytes(AppState state, String category, ShareKeys? keys) =>
    (keys?.acceptsStream ?? false) && state.streamFilesFor(category)
        ? streamFileMaxBytes
        : attachmentMaxBytes;

Future<(Map<String, String>, List<PartnerShareFileInput>)> openPartnerShare(
    AppState state, PartnerShareSelection sel,
    {PartnerRequestItem? item, bool acceptsStream = false}) async {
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
      if (a.sizeBytes > attachmentMaxBytes) {
        // Whole files go up to 10 MB; larger ones only in chunks, to a firm
        // that reads them.
        if (!acceptsStream || !a.isStream) throw PartnerFileTooLarge(a.name);
        files.add(PartnerShareFileInput.chunked(
          name: a.name,
          mimeType: a.mimeType,
          kind: a.kind,
          sizeBytes: a.sizeBytes,
          read: (sink) => state.downloadStreamAttachment(a, sink),
        ));
        continue;
      }
      files.add(PartnerShareFileInput(
        name: a.name,
        mimeType: a.mimeType,
        kind: a.kind,
        bytes: await state.downloadAttachment(a),
      ));
    }
  }
  if (sel.newFiles.isNotEmpty) {
    // Refused before anything is saved, so nothing is left half done.
    for (final f in sel.newFiles) {
      if (f.isLarge && !acceptsStream) throw PartnerFileTooLarge(f.name);
    }
    final record = await state.createRecord(
      categoryId: sel.category,
      subtype: item?.subtype ?? '',
      title: (item?.subtype.isNotEmpty ?? false)
          ? item!.subtype
          : state.categoryName(sel.category),
      fieldValues: const {},
    );
    for (final f in sel.newFiles) {
      await uploadPicked(state,
          recordId: record.id, category: sel.category, picked: f);
      if (f.isLarge) {
        // Read again from this device while it is sent, piece by piece.
        files.add(PartnerShareFileInput.chunked(
          name: f.name,
          mimeType: f.mimeType,
          kind: f.kind,
          sizeBytes: f.size,
          read: (sink) async {
            await for (final piece in rechunk(f.openStream())) {
              await sink(piece);
            }
          },
        ));
        continue;
      }
      files.add(PartnerShareFileInput(
          name: f.name, mimeType: f.mimeType, kind: f.kind, bytes: f.bytes));
    }
  }
  return (fields, files);
}

/// Asks before using a firm's changed key, or, for a firm behind a portal,
/// a change in the staff it assigned to this customer; saves it when the
/// customer agrees. Returns true when accepted.
Future<bool> confirmShareKeyChange(
    BuildContext context, String partnerName, ShareKeys keys) async {
  final state = context.read<AppState>();
  final staff = keys.staff;
  final change = staff == null ? null : await state.staffChange(staff);
  if (!context.mounted) return false;
  final toHead = staff?.toHead ?? false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('share-key-change'),
      title: Text(staff == null
          ? "$partnerName's key has changed"
          : toHead
              ? 'Share with the firm head at $partnerName?'
              : 'Who you share with at $partnerName has changed'),
      content: toHead
          ? Text(
              key: const ValueKey('share-to-head'),
              'No one at $partnerName is assigned to you yet, so your shares '
              'go to the firm head (key ${staff!.keyIds.join(', ')}) until '
              'they assign someone. When they do, this phone asks you '
              'again.\n\nContinue only if this is what you expect. If not, '
              'contact $partnerName or Tijori first.',
            )
          : staff == null
          ? Text(
              'The key this phone used to share with $partnerName is '
              'different now. Firms change keys only rarely. Continue only '
              'if $partnerName told you they changed it; if not, contact '
              'them or Tijori first.',
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('From now on your shares with $partnerName go only to: '
                    '${staff.keyIds.join(', ')}.'),
                const SizedBox(height: 10),
                if (change!.added.isNotEmpty)
                  Text('Added: ${change.added.join(', ')}'),
                if (change.removed.isNotEmpty)
                  Text('Removed: ${change.removed.join(', ')} '
                      '(they get nothing new)'),
                if (change.newKey.isNotEmpty)
                  Text('New key: ${change.newKey.join(', ')} '
                      '(for example a new phone)'),
                const SizedBox(height: 10),
                Text('Continue only if this is what you expect. If not, '
                    'contact $partnerName or Tijori first.'),
              ],
            ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(staff == null
                ? 'Use the new key'
                : toHead
                    ? 'Share with the firm head'
                    : 'Accept the change')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  await state.acceptShareKeys(keys);
  return true;
}

/// Who a share goes to, for the review dialog: the staff the firm assigned
/// to this customer, for a firm behind a portal; nothing for a direct firm.
Widget? shareRecipients(String partnerName, String via, ShareKeys? keys) {
  final staff = keys?.staff;
  if (staff == null) return null;
  final n = staff.keys.length;
  return Column(
    key: const ValueKey('share-recipients'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
          staff.toHead
              ? 'Goes to the firm head at $partnerName: '
                  '${staff.keyIds.join(', ')}'
              : 'Goes to $n staff member${n == 1 ? '' : 's'} at '
                  '$partnerName: ${staff.keyIds.join(', ')}',
          style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text(
          staff.toHead
              ? 'No one is assigned to you yet. Details checked by $via, not '
                  'by Tijori. No one else at the firm can open it.'
              : 'Assigned to you by $partnerName. Details checked by $via, '
                  'not by Tijori. No one else at the firm can open it.',
          style: const TextStyle(color: TijoriTheme.muted, fontSize: 13)),
    ],
  );
}

/// "Through [portal] · Details checked by [portal], not by Tijori".
Widget throughPortal(String via) => Text(
      'Through $via · Details checked by $via, not by Tijori',
      key: const ValueKey('firm-via'),
      style: const TextStyle(color: TijoriTheme.muted, fontSize: 13),
    );

/// The firm changed its name since the customer connected (ADR-017
/// slice 4): shown once, before the next share.
class RenameNotice extends StatelessWidget {
  const RenameNotice(
      {super.key, required this.connection, required this.onAcknowledged});

  final PartnerConnection connection;
  final VoidCallback onAcknowledged;

  @override
  Widget build(BuildContext context) {
    final c = connection;
    final l = c.renamedAt!.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final checkedBy = c.viaPortal ? c.via : 'the firm';
    return Surface(
      key: const ValueKey('firm-renamed'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${c.partnerName} has a new name',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('${c.partnerName} was called ${c.previousName} until '
              '${l.day} ${months[l.month - 1]} ${l.year}. Details checked by '
              '$checkedBy, not by Tijori. If you don\'t recognise the new '
              'name, contact them or Tijori before you share.'),
          const SizedBox(height: 10),
          OutlinedButton(
            key: const ValueKey('firm-renamed-ok'),
            onPressed: () async {
              await context.read<AppState>().acknowledgeRename(c);
              onAcknowledged();
            },
            child: const Text('I understand'),
          ),
        ],
      ),
    );
  }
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
    this.connection,
  });

  final String partnerId;
  final String partnerName;

  /// The customer's connection with the firm: whether it comes through a
  /// partner portal and whether it changed its name (ADR-017 slice 4).
  final PartnerConnection? connection;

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
  ShareKeys? _keys;
  FirmKeyCheck? _check;
  bool _renamed = false;
  String? _error;
  late PartnerShareSelection _sel = PartnerShareSelection(
      category: widget.item?.category ?? widget.categories.first);
  late String _purpose = widget.request?.purpose ?? 'other';
  static const _days = partnerShareAccessDays;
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
      final c = widget.connection;
      final (keys, check) = await state.loadShareKeys(widget.partnerId,
          viaPortal: c?.viaPortal ?? false);
      final renamed = c != null && await state.needsRenameNotice(c);
      if (mounted) {
        setState(() {
          _keys = keys;
          _check = check;
          _renamed = renamed;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't check ${widget.partnerName}. Try again.");
      }
    }
  }

  Future<void> _acceptNewKey() async {
    if (_keys == null) return;
    if (await confirmShareKeyChange(context, widget.partnerName, _keys!) &&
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
    final picked = await pickAttachment(context,
        title: 'Upload a new file',
        maxBytes: newShareFileMaxBytes(
            context.read<AppState>(), _sel.category, _keys));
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
    final until = _day(DateTime.now().add(const Duration(days: _days)));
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
            if (shareRecipients(widget.partnerName,
                    widget.connection?.via ?? '', _keys)
                case final who?) ...[
              const SizedBox(height: 12),
              who,
            ],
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
          await openPartnerShare(state, _sel,
              item: widget.item, acceptsStream: _keys!.acceptsStream);
      await state.shareWithPartner(
        firmKey: _keys!.firm,
        staffKeys: _keys!.staff,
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
    } on PartnerFileTooLarge catch (e) {
      if (!mounted) return;
      setState(() => _sharing = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _sharing = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Couldn't share. Nothing was sent; try again.")));
    }
  }

  /// Ticking a record chooses all its details and all its files.
  Future<void> _toggleRecord(Record r, bool on) async {
    if (!on) {
      setState(() {
        _sel.records.remove(r.id);
        _sel.fields.remove(r.id);
        _sel.files.remove(r.id);
      });
      return;
    }
    await _loadFiles(r);
    if (!mounted) return;
    setState(() {
      _sel.records[r.id] = r;
      _sel.fields[r.id] = {for (final f in r.fields) f.fieldKey};
      _sel.files[r.id] = [...?_attachments[r.id]];
    });
  }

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
    final via = widget.connection?.via ?? '';
    final top = <Widget>[
      if (via.isNotEmpty && !widget.selectOnly) ...[
        throughPortal(via),
        const SizedBox(height: 12),
      ],
    ];
    final gate = _gate();
    if (gate != null) {
      return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [...top, gate]);
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [...top, _choices(state)]);
  }

  /// What stops sharing for now: the firm isn't ready, its key or assigned
  /// staff changed, or it changed its name since the customer connected.
  Widget? _gate() {
    if (_check == FirmKeyCheck.notReady && _keys?.staff != null) {
      return Surface(
        key: const ValueKey('firm-no-staff'),
        child: Text(
          "${widget.partnerName} hasn't assigned anyone to you yet, so you "
          "can't share with them. Ask them to assign the staff who handle "
          'your work.',
        ),
      );
    }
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
            Text(
                _keys?.staff?.toHead ?? false
                    ? "${widget.partnerName} hasn't assigned anyone to you yet"
                    : _keys?.staff != null
                        ? 'Who you share with at ${widget.partnerName} has changed'
                        : "${widget.partnerName}'s key has changed",
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(_keys?.staff?.toHead ?? false
                ? 'You can share with the firm head instead. Nothing will be '
                    'shared until you check who that is.'
                : 'Nothing will be shared until you check it.'),
            const SizedBox(height: 10),
            OutlinedButton(
                onPressed: _acceptNewKey,
                child: Text(_keys?.staff?.toHead ?? false
                    ? 'Review who gets it'
                    : 'Review the change')),
          ],
        ),
      );
    }
    if (_renamed && widget.connection != null) {
      return RenameNotice(
        connection: widget.connection!,
        onAcknowledged: () {
          if (mounted) setState(() => _renamed = false);
        },
      );
    }
    return null;
  }

  Widget _choices(AppState state) {
    final records = _records(state);
    final item = widget.item;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.selectOnly
              ? 'Tick the records to send, with all their details and files. '
                  'Nothing is sent until you submit your response.'
              : 'Choose which records to share. Each goes with all its '
                  'details and files, encrypted on this phone so only this '
                  'firm can open it.',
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
              child: CheckboxListTile(
                key: ValueKey('share-record-${r.id}'),
                value: _sel.records.containsKey(r.id),
                onChanged: (on) => _toggleRecord(r, on == true),
                title: Text(recordTitle(r,
                    categoryName: state.categoryName(r.category))),
                subtitle: Text([
                  if (r.subtype.isNotEmpty) r.subtype,
                  '${r.fields.length} '
                      '${r.fields.length == 1 ? 'detail' : 'details'}',
                  if (_attachments[r.id] case final files?
                      when files.isNotEmpty)
                    '${files.length} ${files.length == 1 ? 'file' : 'files'}',
                ].join(' · ')),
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
