import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/partner_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/attachment_picker.dart';
import 'partner_share_screen.dart';

/// How the customer answers a requested document.
enum _Answer { upload, existing, decline }

/// Opens the review of one requested document: a dialog on wide screens,
/// full screen on phones. Returns true when an answer was sent.
Future<bool> showPartnerRequestReview(
  BuildContext context, {
  required PartnerRequestInfo request,
  required PartnerRequestItem item,
  required List<String> categories,
  PartnerConnection? connection,
}) async {
  final wide = MediaQuery.sizeOf(context).width >= 720;
  final review = PartnerRequestReviewScreen(
      request: request,
      item: item,
      categories: categories,
      connection: connection);
  final answered = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => wide
        ? Dialog(
            insetPadding: const EdgeInsets.all(24),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680, maxHeight: 860),
              child: review,
            ),
          )
        : Dialog.fullscreen(child: review),
  );
  return answered == true;
}

/// Review one document a firm asked for and respond (ADR-017 slice 3):
/// upload a document, select an existing Tijori record, or decline.
/// Nothing is sent until the customer ticks that they reviewed the notice,
/// submits, and confirms the recorded share notice.
class PartnerRequestReviewScreen extends StatefulWidget {
  const PartnerRequestReviewScreen({
    super.key,
    required this.request,
    required this.item,
    required this.categories,
    this.connection,
  });

  final PartnerRequestInfo request;
  final PartnerRequestItem item;

  /// The customer's connection with the firm, for a name change since they
  /// connected (ADR-017 slice 4).
  final PartnerConnection? connection;

  /// The firm's connected categories.
  final List<String> categories;

  @override
  State<PartnerRequestReviewScreen> createState() =>
      _PartnerRequestReviewScreenState();
}

class _PartnerRequestReviewScreenState
    extends State<PartnerRequestReviewScreen> {
  ShareKeys? _keys;
  FirmKeyCheck? _check;
  bool _renamed = false;
  bool _keyFailed = false;
  _Answer? _answer;
  PartnerShareSelection? _pick;
  static const _days = partnerShareAccessDays;
  final _note = TextEditingController();
  bool _read = false;
  bool _sending = false;

  PartnerRequestInfo get _r => widget.request;
  PartnerRequestItem get _item => widget.item;
  bool get _canShare => _check == FirmKeyCheck.ready && !_renamed;
  String get _via => widget.connection?.via ?? _r.via;

  @override
  void initState() {
    super.initState();
    _loadKey();
  }

  @override
  void dispose() {
    _note.dispose();
    _pick?.discard();
    super.dispose();
  }

  Future<void> _loadKey() async {
    final state = context.read<AppState>();
    try {
      final (keys, check) =
          await state.loadShareKeys(_r.partnerId, viaPortal: _via.isNotEmpty);
      final c = widget.connection;
      final renamed = c != null && await state.needsRenameNotice(c);
      if (!mounted) return;
      setState(() {
        _keys = keys;
        _check = check;
        _renamed = renamed;
        _answer = _canShare ? _Answer.upload : _Answer.decline;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _keyFailed = true;
          _answer = _Answer.decline;
        });
      }
    }
  }

  Future<void> _acceptNewKey() async {
    if (_keys == null) return;
    if (await confirmShareKeyChange(context, _r.partnerName, _keys!) &&
        mounted) {
      setState(() => _check = FirmKeyCheck.ready);
    }
  }

  void _renameSeen() {
    if (mounted) setState(() => _renamed = false);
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
  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  void _setAnswer(_Answer a) => setState(() {
        if (a != _answer) {
          _pick?.discard();
          _pick = null;
        }
        _answer = a;
      });

  Future<void> _addFile() async {
    final picked = await pickAttachment(context,
        title: 'Upload a document',
        maxBytes: newShareFileMaxBytes(
            context.read<AppState>(), _item.category, _keys));
    if (picked == null) return;
    if (!mounted) {
      picked.discard();
      return;
    }
    setState(() {
      (_pick ??= PartnerShareSelection(category: _item.category))
          .newFiles
          .add(picked);
    });
  }

  Future<void> _chooseRecords() async {
    final sel = await Navigator.of(context).push<PartnerShareSelection>(
      MaterialPageRoute(
        builder: (_) => PartnerShareScreen(
          partnerId: _r.partnerId,
          partnerName: _r.partnerName,
          categories: widget.categories,
          request: _r,
          item: _item,
          selectOnly: true,
        ),
      ),
    );
    if (sel == null) return;
    if (!mounted) {
      sel.discard();
      return;
    }
    setState(() {
      _pick?.discard();
      _pick = sel;
    });
  }

  bool get _answered => switch (_answer) {
        _Answer.decline => true,
        _Answer.upload || _Answer.existing => (_pick?.count ?? 0) > 0,
        null => false,
      };

  bool get _ready => _answered && _read && !_sending;

  Future<void> _submit() async {
    final declining = _answer == _Answer.decline;
    final until = _day(DateTime.now().add(const Duration(days: _days)));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('partner-request-confirm'),
        // The large-file note can make it taller than a small phone.
        scrollable: true,
        title: Text(declining
            ? 'Decline "${_item.name}"?'
            : 'Share with ${_r.partnerName}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!declining) ...[
              Text('${_pick!.count} item${_pick!.count == 1 ? '' : 's'} · '
                  '$_days days',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              if (shareRecipients(_r.partnerName, _via, _keys)
                  case final who?) ...[
                const SizedBox(height: 12),
                who,
              ],
              const SizedBox(height: 12),
              // Recorded with the share (ADR-015): the wording is fixed.
              Text(partnerShareNoticeFor(_r.partnerName, _purpose, until)),
              if (largeShareNotice(_pick!, _r.partnerName,
                      acceptsStream: _keys?.acceptsStream ?? false)
                  case final large?) ...[
                const SizedBox(height: 12),
                large,
              ],
            ] else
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
              child: Text(declining ? 'Decline' : 'Share')),
        ],
      ),
    );
    if (ok == true) await _send(declining);
  }

  Future<void> _send(bool declining) async {
    final state = context.read<AppState>();
    setState(() => _sending = true);
    try {
      if (declining) {
        await state.declinePartnerRequest(_r.id, itemIds: [_item.id]);
      } else {
        await runPartnerShare(
          context,
          state,
          _pick!,
          firm: _r.partnerName,
          acceptsStream: _keys!.acceptsStream,
          item: _item,
          share: (fields, files, progress) => state.shareWithPartner(
            firmKey: _keys!.firm,
            staffKeys: _keys!.staff,
            category: _item.category,
            purpose: _r.purpose,
            accessDays: _days,
            fields: fields,
            files: files,
            note: _note.text,
            requestId: _r.id,
            requestItemIds: [_item.id],
            onFileProgress: progress?.sending,
            onRetry: progress?.retrying,
          ),
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } on PartnerFileTooLarge catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              "Couldn't send your response. Nothing was sent; try again.")));
    }
  }

  // ------------------------------------------------------------------ layout

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            _header(),
            const Divider(height: 1),
            Expanded(
              child: _check == null && !_keyFailed
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                      children: _body(context.watch<AppState>()),
                    ),
            ),
            const Divider(height: 1),
            _footer(),
          ],
        ),
      ),
    );
  }

  Widget _header() => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
        child: Row(children: [
          const Expanded(
            child: Text('Review partner document request',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: _sending ? null : () => Navigator.pop(context, false),
            icon: const Icon(Icons.close),
          ),
        ]),
      );

  Widget _footer() => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed:
                    _sending ? null : () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const ValueKey('request-submit'),
                onPressed: _ready ? _submit : null,
                child: _sending
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Submit response'),
              ),
            ],
          ),
        ),
      );

  List<Widget> _body(AppState state) {
    final r = _r;
    final item = _item;
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(item.name,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          const _Badge('Pending your response'),
        ],
      ),
      const SizedBox(height: 4),
      Text('${r.partnerName} · ${partnerKindLabel(r.partnerKind)} · asked on '
          '${_day(r.createdAt)}',
          style: const TextStyle(color: TijoriTheme.muted, fontSize: 13)),
      if (_via.isNotEmpty) ...[
        const SizedBox(height: 2),
        throughPortal(_via),
      ],
      const SizedBox(height: 14),
      const Divider(height: 1),
      const SizedBox(height: 14),
      if (_firmNotice() case final notice?) ...[notice, const SizedBox(height: 14)],
      _pair(
        _Field('Category', state.categoryName(item.category)),
        _Field('Family member', r.forPerson ?? 'Not given'),
      ),
      _pair(
        _Field('Document type',
            item.subtype.isEmpty ? 'Not given' : item.subtype),
        _Field('Due date', _day(r.dueDate)),
      ),
      _Field('Purpose', _cap(_purpose), tall: true),
      _Field('Specific reason', r.reason ?? 'No reason given', tall: true),
      const SizedBox(height: 4),
      _notice(),
      const SizedBox(height: 18),
      _label('Choose how to respond'),
      DropdownButtonFormField<_Answer>(
        key: const ValueKey('request-response'),
        initialValue: _answer,
        isExpanded: true,
        decoration: const InputDecoration(),
        items: [
          DropdownMenuItem(
            value: _Answer.upload,
            enabled: _canShare,
            child: Text('Upload a document for this request',
                style: _canShare ? null : const TextStyle(color: Colors.grey)),
          ),
          DropdownMenuItem(
            value: _Answer.existing,
            enabled: _canShare,
            child: Text('Select an existing Tijori record',
                style: _canShare ? null : const TextStyle(color: Colors.grey)),
          ),
          const DropdownMenuItem(
            value: _Answer.decline,
            child: Text('Decline this request'),
          ),
        ],
        onChanged: _sending ? null : (v) => v == null ? null : _setAnswer(v),
      ),
      const SizedBox(height: 14),
      if (_answer == _Answer.upload) ..._uploadArea(),
      if (_answer == _Answer.existing) ..._existingArea(),
      if (_answer != _Answer.decline) ...[
        _label('Message to partner (optional)'),
        TextField(
          key: const ValueKey('request-note'),
          controller: _note,
          maxLength: 500,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'Add a note or ask a question',
            helperText: 'Encrypted: only the firm can read it.',
          ),
        ),
      ],
      CheckboxListTile(
        key: const ValueKey('request-read'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        dense: true,
        value: _read,
        onChanged: (v) => setState(() => _read = v == true),
        title: const Text(
            'I have reviewed the purpose and privacy notice for this request.'),
      ),
    ];
  }

  Widget? _firmNotice() {
    final name = _r.partnerName;
    if (_keyFailed) {
      return _Banner(
        key: const ValueKey('request-firm-unknown'),
        text: "Couldn't check $name right now, so you can't share yet. You can "
            'still decline, or try again later.',
      );
    }
    if (_check == FirmKeyCheck.notReady && _keys?.staff != null) {
      return _Banner(
        key: const ValueKey('request-firm-no-staff'),
        text: "$name hasn't assigned anyone to you yet, so you can't share "
            'with them. You can decline now, or come back to this request '
            'later.',
      );
    }
    if (_check == FirmKeyCheck.notReady) {
      return _Banner(
        key: const ValueKey('request-firm-not-ready'),
        text: "$name hasn't finished setting up with Tijori, so you can't "
            'share with them yet. You can decline now, or come back to this '
            'request later.',
      );
    }
    if (_check == FirmKeyCheck.changed && (_keys?.staff?.toHead ?? false)) {
      return _Banner(
        key: const ValueKey('request-firm-to-head'),
        text: "$name hasn't assigned anyone to you yet. You can share with "
            'the firm head instead, after you check who that is. You can '
            'still decline.',
        action: OutlinedButton(
            onPressed: _acceptNewKey, child: const Text('Review who gets it')),
      );
    }
    if (_check == FirmKeyCheck.changed) {
      return _Banner(
        key: const ValueKey('request-firm-key-changed'),
        text: _keys?.staff != null
            ? 'Who you share with at $name has changed. Nothing can be '
                'shared until you check it. You can still decline.'
            : "$name's key has changed. Nothing can be shared until you check "
                'it. You can still decline.',
        action: OutlinedButton(
            onPressed: _acceptNewKey, child: const Text('Review the change')),
      );
    }
    if (_renamed && widget.connection != null) {
      return RenameNotice(
          connection: widget.connection!, onAcknowledged: _renameSeen);
    }
    return null;
  }

  Widget _notice() {
    final name = _r.partnerName;
    final why =
        _r.reason == null ? _cap(_purpose) : '${_cap(_purpose)} — ${_r.reason}';
    return Container(
      key: const ValueKey('request-notice'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FBFF),
        border: Border.all(color: TijoriTheme.line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Digital Privacy Notice',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const _NoticeItem('What is requested',
              'Only the document and related details you choose to share.'),
          _NoticeItem('Why it is used', why),
          _NoticeItem('Who has access',
              "$name. It is encrypted on this phone, so Tijori can't read it."),
          const _NoticeItem('How it is protected',
              'Encrypted on this phone before it leaves. You choose how long '
                  'they can open it, and you can stop sharing at any time '
                  'from the Shared tab.'),
          const SizedBox(height: 10),
          Text('A request alone gives $name nothing. Nothing is shared until '
              'you submit.',
              style: const TextStyle(color: TijoriTheme.muted, fontSize: 12)),
        ],
      ),
    );
  }

  List<Widget> _uploadArea() => [
        _label('Select document'),
        for (final f in _pick?.newFiles ?? const <PickedAttachment>[])
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.upload_file),
            title: Text(f.name),
            trailing: IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close),
              onPressed: _sending
                  ? null
                  : () => setState(() {
                        _pick!.newFiles.remove(f);
                        f.discard();
                      }),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('request-choose-file'),
            onPressed: _sending ? null : _addFile,
            icon: const Icon(Icons.attach_file),
            label: Text((_pick?.newFiles.isEmpty ?? true)
                ? 'Choose file'
                : 'Add another file'),
          ),
        ),
        const SizedBox(height: 4),
        const Text('Saved to your vault, then shared with this firm.',
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12)),
        const SizedBox(height: 14),
      ];

  List<Widget> _existingArea() => [
        _label('Select record'),
        Row(children: [
          Expanded(
            child: Text(
              (_pick?.count ?? 0) == 0
                  ? 'Nothing chosen yet'
                  : '${_pick!.count} chosen from your records',
              style: const TextStyle(color: TijoriTheme.muted),
            ),
          ),
          OutlinedButton(
            key: const ValueKey('request-choose-records'),
            onPressed: _sending ? null : _chooseRecords,
            child: Text((_pick?.count ?? 0) == 0
                ? 'Choose from your records'
                : 'Change'),
          ),
        ]),
        const SizedBox(height: 14),
      ];

  static Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF536A87))),
      );

  static Widget _pair(Widget a, Widget b) => LayoutBuilder(
        builder: (context, c) => c.maxWidth < 440
            ? Column(children: [a, b])
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: a),
                  const SizedBox(width: 14),
                  Expanded(child: b),
                ],
              ),
      );
}

/// A read-only labelled box, as in the request details.
class _Field extends StatelessWidget {
  const _Field(this.label, this.value, {this.tall = false});

  final String label;
  final String value;
  final bool tall;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PartnerRequestReviewScreenState._label(label),
            Container(
              width: double.infinity,
              constraints: BoxConstraints(minHeight: tall ? 72 : 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFFDFE7F0)),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(value, style: const TextStyle(height: 1.4)),
            ),
          ],
        ),
      );
}

class _NoticeItem extends StatelessWidget {
  const _NoticeItem(this.title, this.text);

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFEDF1F6))),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 4),
            Text(text,
                style: const TextStyle(
                    color: TijoriTheme.muted, fontSize: 12, height: 1.45)),
          ],
        ),
      );
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF4DF),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text,
            style: const TextStyle(
                color: Color(0xFFA96B0E),
                fontSize: 11,
                fontWeight: FontWeight.w700)),
      );
}

class _Banner extends StatelessWidget {
  const _Banner({super.key, required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF4DF),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, style: const TextStyle(height: 1.4)),
            if (action != null) ...[const SizedBox(height: 10), action!],
          ],
        ),
      );
}
