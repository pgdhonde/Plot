import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/partner_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/tijori_ui.dart';
import 'partner_share_screen.dart';

/// How the customer answers one item of a firm's request.
enum _Answer { none, records, upload, decline }

/// Review a firm's document request and answer every item in one go
/// (ADR-017 slice 3): pick from your records, upload a new file, or
/// decline. Nothing is sent until the customer submits and confirms the
/// recorded share notice. Returns true when an answer was saved.
class PartnerRequestReviewScreen extends StatefulWidget {
  const PartnerRequestReviewScreen({
    super.key,
    required this.request,
    required this.categories,
  });

  final PartnerRequestInfo request;

  /// The firm's connected categories.
  final List<String> categories;

  @override
  State<PartnerRequestReviewScreen> createState() =>
      _PartnerRequestReviewScreenState();
}

class _PartnerRequestReviewScreenState
    extends State<PartnerRequestReviewScreen> {
  FirmKey? _key;
  FirmKeyCheck? _check;
  bool _keyFailed = false;
  final Map<String, _Answer> _answers = {};
  final Map<String, PartnerShareSelection> _picks = {};
  int _days = 30;
  final _note = TextEditingController();
  bool _read = false;
  bool _sending = false;

  PartnerRequestInfo get _r => widget.request;
  List<PartnerRequestItem> get _open =>
      _r.items.where((i) => i.isOpen).toList();
  bool get _canShare => _check == FirmKeyCheck.ready;

  @override
  void initState() {
    super.initState();
    _loadKey();
  }

  @override
  void dispose() {
    _note.dispose();
    for (final p in _picks.values) {
      p.discard();
    }
    super.dispose();
  }

  Future<void> _loadKey() async {
    final state = context.read<AppState>();
    try {
      final key = await state.loadFirmKey(_r.partnerId);
      final check = await state.checkFirmKey(key);
      if (mounted) {
        setState(() {
          _key = key;
          _check = check;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _keyFailed = true);
    }
  }

  Future<void> _acceptNewKey() async {
    if (_key == null) return;
    if (await confirmFirmKeyChange(context, _r.partnerName, _key!) &&
        mounted) {
      setState(() => _check = FirmKeyCheck.ready);
    }
  }

  static String _day(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]} ${l.year}';
  }

  String get _purpose => partnerPurposes[_r.purpose] ?? _r.purpose;

  String get _kindLabel => partnerKindLabel(_r.partnerKind);

  void _clearPick(String itemId) => _picks.remove(itemId)?.discard();

  Future<void> _choose(PartnerRequestItem item, _Answer a) async {
    if (a == _Answer.records) {
      final sel = await Navigator.of(context).push<PartnerShareSelection>(
        MaterialPageRoute(
          builder: (_) => PartnerShareScreen(
            partnerId: _r.partnerId,
            partnerName: _r.partnerName,
            categories: widget.categories,
            request: _r,
            item: item,
            selectOnly: true,
          ),
        ),
      );
      if (!mounted) {
        sel?.discard();
        return;
      }
      if (sel == null) return;
      setState(() {
        _clearPick(item.id);
        _picks[item.id] = sel;
        _answers[item.id] = _Answer.records;
      });
    } else if (a == _Answer.upload) {
      final picked = await pickAttachment(context, title: 'Upload a new file');
      if (picked == null) return;
      if (!mounted) {
        picked.discard();
        return;
      }
      setState(() {
        if (_answers[item.id] != _Answer.upload) _clearPick(item.id);
        _picks
            .putIfAbsent(
                item.id, () => PartnerShareSelection(category: item.category))
            .newFiles
            .add(picked);
        _answers[item.id] = _Answer.upload;
      });
    } else {
      setState(() {
        _clearPick(item.id);
        _answers[item.id] = a;
      });
    }
  }

  bool _answered(PartnerRequestItem i) => switch (_answers[i.id]) {
        _Answer.decline => true,
        _Answer.records || _Answer.upload => (_picks[i.id]?.count ?? 0) > 0,
        _ => false,
      };

  List<PartnerRequestItem> get _toShare => [
        for (final i in _open)
          if (_answers[i.id] == _Answer.records ||
              _answers[i.id] == _Answer.upload)
            i,
      ];
  List<PartnerRequestItem> get _toDecline => [
        for (final i in _open)
          if (_answers[i.id] == _Answer.decline) i,
      ];

  bool get _ready =>
      _open.isNotEmpty && _open.every(_answered) && _read && !_sending;

  Future<void> _submit() async {
    final sharing = _toShare;
    final declining = _toDecline;
    final until = _day(DateTime.now().add(Duration(days: _days)));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('partner-request-confirm'),
        title: Text(sharing.isEmpty
            ? 'Decline this request?'
            : 'Share with ${_r.partnerName}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sharing.isNotEmpty)
              Text('Sharing ${sharing.length} · $_days days',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            if (declining.isNotEmpty)
              Text('Declining ${declining.length}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            if (sharing.isNotEmpty)
              // Recorded with each share (ADR-015): the wording is fixed.
              Text(partnerShareNoticeFor(_r.partnerName, _purpose, until))
            else
              Text('${_r.partnerName} is told you declined. Nothing is '
                  'shared.'),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(sharing.isEmpty ? 'Decline' : 'Submit')),
        ],
      ),
    );
    if (ok == true) await _send(sharing, declining);
  }

  Future<void> _send(List<PartnerRequestItem> sharing,
      List<PartnerRequestItem> declining) async {
    final state = context.read<AppState>();
    setState(() => _sending = true);
    var shared = 0;
    try {
      // One share per item, so each answer is tied to what was asked.
      for (final item in sharing) {
        final (fields, files) =
            await openPartnerShare(state, _picks[item.id]!, item: item);
        await state.shareWithPartner(
          firmKey: _key!,
          category: item.category,
          purpose: _r.purpose,
          accessDays: _days,
          fields: fields,
          files: files,
          note: _note.text,
          requestId: _r.id,
          requestItemIds: [item.id],
        );
        shared++;
      }
      if (declining.isNotEmpty) {
        await state.declinePartnerRequest(_r.id,
            itemIds: [for (final i in declining) i.id]);
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(shared == 0
            ? "Couldn't send your response. Nothing was sent; try again."
            : 'Only part of your response was sent ($shared of '
                '${sharing.length} shared). Open the request again to '
                'finish.'),
      ));
      if (shared > 0) Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Review request')),
      body: _check == null && !_keyFailed
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 40),
              children: [ContentWidth(max: 760, child: _body(state))],
            ),
    );
  }

  Widget _body(AppState state) {
    final r = _r;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(r.partnerName,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        Text('$_kindLabel · asked on ${_day(r.createdAt)}',
            style: const TextStyle(color: TijoriTheme.muted)),
        const SizedBox(height: 14),
        if (_keyFailed)
          Surface(
            key: const ValueKey('request-firm-unknown'),
            child: Text("Couldn't check ${r.partnerName} right now, so you "
                "can't share yet. You can still decline, or try again later."),
          )
        else if (_check == FirmKeyCheck.notReady)
          Surface(
            key: const ValueKey('request-firm-not-ready'),
            child: Text(
              "${r.partnerName} hasn't finished setting up with Tijori, so "
              "you can't share with them yet. You can decline now, or come "
              'back to this request later.',
            ),
          )
        else if (_check == FirmKeyCheck.changed)
          Surface(
            key: const ValueKey('request-firm-key-changed'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("${r.partnerName}'s key has changed",
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                const Text('Nothing can be shared until you check it. You '
                    'can still decline.'),
                const SizedBox(height: 10),
                OutlinedButton(
                    onPressed: _acceptNewKey,
                    child: const Text('Review the change')),
              ],
            ),
          ),
        if (!_canShare) const SizedBox(height: 14),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Request details',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              if (r.forPerson != null) _Line('For', r.forPerson!),
              _Line('Needed by', _day(r.dueDate)),
              _Line('Purpose',
                  _purpose[0].toUpperCase() + _purpose.substring(1)),
              if (r.reason != null) _Line('Their reason', r.reason!),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Surface(
          key: const ValueKey('request-notice'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Before you share',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              const _Line('What is asked for',
                  'Only the documents listed below. You choose exactly what '
                      'goes.'),
              _Line('Why',
                  r.reason == null ? _purpose : '$_purpose — ${r.reason}'),
              _Line('Who can open it',
                  "${r.partnerName}. It is encrypted on this phone, so Tijori "
                      "can't read it."),
              const _Line('How long',
                  'Until the date you choose. You can stop sharing at any '
                      'time from the Shared tab.'),
              const SizedBox(height: 4),
              Text('A request alone gives ${r.partnerName} nothing. Nothing '
                  'is shared until you submit.'),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const Text('What they asked for',
            style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final item in r.items) _itemCard(state, item),
        if (_toShare.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text('How long they can open it',
              style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SegmentedButton<int>(
            key: const ValueKey('request-days'),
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
              labelText: 'Message to the firm (optional)',
              helperText: 'Encrypted: only the firm can read it.',
            ),
          ),
        ],
        const SizedBox(height: 6),
        CheckboxListTile(
          key: const ValueKey('request-read'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _read,
          onChanged: (v) => setState(() => _read = v == true),
          title: const Text(
              'I have read what this firm is asking for and why.'),
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const ValueKey('request-submit'),
          onPressed: _ready ? _submit : null,
          child: _sending
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_open.every(_answered)
                  ? 'Submit response'
                  : 'Answer every item to submit'),
        ),
      ],
    );
  }

  Widget _itemCard(AppState state, PartnerRequestItem item) {
    final answer = _answers[item.id] ?? _Answer.none;
    final pick = _picks[item.id];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Surface(
        key: ValueKey('request-item-${item.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.name,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(state.categoryName(item.category),
                style: const TextStyle(color: TijoriTheme.muted)),
            const SizedBox(height: 8),
            if (!item.isOpen)
              Text(item.status == 'shared' ? 'Already shared' : 'Declined',
                  style: const TextStyle(fontWeight: FontWeight.w600))
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    key: ValueKey('answer-records-${item.id}'),
                    label: const Text('Pick from my records'),
                    selected: answer == _Answer.records,
                    onSelected: _canShare && !_sending
                        ? (_) => _choose(item, _Answer.records)
                        : null,
                  ),
                  ChoiceChip(
                    key: ValueKey('answer-upload-${item.id}'),
                    label: const Text('Upload a new file'),
                    selected: answer == _Answer.upload,
                    onSelected: _canShare && !_sending
                        ? (_) => _choose(item, _Answer.upload)
                        : null,
                  ),
                  ChoiceChip(
                    key: ValueKey('answer-decline-${item.id}'),
                    label: const Text('Decline'),
                    selected: answer == _Answer.decline,
                    onSelected: _sending
                        ? null
                        : (_) => _choose(item, _Answer.decline),
                  ),
                ],
              ),
              if (answer == _Answer.records && pick != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                          '${pick.count} chosen from your records',
                          style: const TextStyle(color: TijoriTheme.muted)),
                    ),
                    TextButton(
                      onPressed: _sending
                          ? null
                          : () => _choose(item, _Answer.records),
                      child: const Text('Change'),
                    ),
                  ]),
                ),
              if (answer == _Answer.upload && pick != null) ...[
                for (final f in pick.newFiles)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.upload_file),
                    title: Text(f.name),
                    subtitle: const Text('Saved to your vault, then shared'),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close),
                      onPressed: _sending
                          ? null
                          : () => setState(() {
                                pick.newFiles.remove(f);
                                f.discard();
                              }),
                    ),
                  ),
                TextButton.icon(
                  onPressed:
                      _sending ? null : () => _choose(item, _Answer.upload),
                  icon: const Icon(Icons.add),
                  label: const Text('Add another file'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text.rich(TextSpan(children: [
          TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          TextSpan(text: value),
        ])),
      );
}
