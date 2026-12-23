import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/connected_information_registry.dart';
import '../models/attachment_models.dart';
import '../models/consent_models.dart';
import '../models/contact_models.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../models/share_models.dart';
import '../screens/confirm_person_screen.dart';
import '../screens/people_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'attachment_view.dart';
import 'record_form.dart';
import 'shared_files.dart';

/// Why a record is shared (stored as a code; the server allows only these).
const sharePurposes = [
  ('', 'Not stated'),
  ('family_info', 'So the family knows'),
  ('emergency', 'For an emergency'),
  ('legal_help', 'Legal help'),
  ('tax_filing', 'Tax filing'),
  ('insurance_claim', 'Insurance claim'),
  ('property_sale', 'Property sale or transfer'),
  ('other', 'Something else'),
];

const _avatarColors = [
  Color(0xFF245BC1),
  Color(0xFF1E8E3E),
  Color(0xFFB26A00),
  Color(0xFF8E24AA),
  Color(0xFF00838F),
  Color(0xFFC5221F),
];

/// A person's avatar colour, the same wherever they appear.
Color avatarColorFor(String email) => _avatarColors[
    email.codeUnits.fold<int>(0, (a, b) => a + b) % _avatarColors.length];

/// "Shared with" row on a record: one initials circle per person, plus a
/// Share button. Hidden for people who can't manage sharing.
class SharedWithBar extends StatefulWidget {
  const SharedWithBar({super.key, required this.record, this.onAddDetails});

  final Record record;

  /// Opens the record's edit screen, offered when it has nothing to share.
  final VoidCallback? onAddDetails;

  @override
  State<SharedWithBar> createState() => _SharedWithBarState();
}

class _SharedWithBarState extends State<SharedWithBar> {
  List<ShareGrantItem>? _shares;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final shares =
          await context.read<AppState>().loadRecordShares(widget.record.id);
      if (mounted) setState(() => _shares = shares);
    } catch (_) {
      if (mounted) setState(() => _shares = const []);
    }
  }

  Future<void> _share() async {
    final shared = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: _ShareSheet(
          record: widget.record,
          existing: _shares ?? const [],
          onAccessChanged: _load,
        ),
      ),
    );
    if (shared == _addDetails) {
      widget.onAddDetails?.call();
    } else if (shared == true) {
      await _load();
    }
  }

  Future<void> _open(ShareGrantItem grant) async {
    final revoked = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (_) => _GrantSheet(grant: grant),
    );
    if (revoked == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final shares = _shares;
    if (shares == null) return const SizedBox(height: 40);

    return Row(
      children: [
        const Text('Shared with', style: TextStyle(color: TijoriTheme.muted)),
        const SizedBox(width: 10),
        Expanded(
          child: shares.isEmpty
              ? const Text('only your family',
                  style: TextStyle(color: TijoriTheme.muted))
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final g in shares)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Tooltip(
                            message: g.email,
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => _open(g),
                              child: CircleAvatar(
                                radius: 17,
                                backgroundColor: avatarColorFor(g.email),
                                child: Text(
                                  g.initials,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        TextButton.icon(
          onPressed: _share,
          icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
          label: const Text('Share'),
        ),
      ],
    );
  }
}

/// Offers to share a record the user has just added with their family
/// members (family only; trusted contacts stay on the record's Share
/// button). Nobody is ticked to start with. Skipped when the record has no
/// details yet or the user chose "Don't ask me again".
Future<void> offerShareAfterAdd(BuildContext context, Record record) async {
  if (record.fields.isEmpty) return;
  final state = context.read<AppState>();
  if (!await state.askShareAfterAdd() || !context.mounted) return;
  await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _ShareSheet(
        record: record,
        existing: const [],
        onAccessChanged: () async {},
        afterAdd: true,
      ),
    ),
  );
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.record,
    required this.existing,
    required this.onAccessChanged,
    this.afterAdd = false,
  });

  final Record record;

  /// Opened straight after the record was added: family only, a "Not now"
  /// button and "Don't ask me again".
  final bool afterAdd;

  /// People who already have access to this record.
  final List<ShareGrantItem> existing;

  /// Called after access is removed, so the record's initials refresh.
  final Future<void> Function() onAccessChanged;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

/// The share sheet's answer when the user wants to add details first.
const _addDetails = 'add-details';

class _ShareSheetState extends State<_ShareSheet> {
  /// The people ticked to share with (contact ids).
  final Set<String> _personIds = {};
  late final List<ShareGrantItem> _granted = [...widget.existing];
  String? _removingId;

  ShareGrantItem? _grantFor(ContactItem c) => _granted
      .where((g) => g.email.toLowerCase() == c.email.toLowerCase())
      .firstOrNull;

  Future<void> _removeAccess(ContactItem c, ShareGrantItem grant) async {
    var alsoConnected = _connected.isNotEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text("Remove ${c.displayName}'s access?"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'They will no longer see this record. You can share it with '
                'them again later.',
              ),
              if (_connected.isNotEmpty)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: alsoConnected,
                  onChanged: (v) => setLocal(() => alsoConnected = v ?? false),
                  title: const Text(
                    'Also remove access to its connected information',
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove access'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _removingId = grant.id);
    try {
      final state = context.read<AppState>();
      await state.revokeShare(grant.id);
      if (alsoConnected) {
        await state.revokeConnectedShares(widget.record.id, grant.email);
      }
      if (!mounted) return;
      setState(() {
        _granted.removeWhere((g) => g.id == grant.id);
        _removingId = null;
      });
      await widget.onAccessChanged();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _removingId = null;
        _error = 'Could not remove access. Try again.';
      });
    }
  }

  /// Every detail of the record is shared; there is no per-detail choice.
  late final List<String> _fields = [
    for (final f in widget.record.fields) f.fieldKey,
  ];

  /// The record's attached files, all shared (ADR-013). null while loading.
  List<AttachmentItem>? _files;

  /// "Don't ask me again" ticked (just-added mode); saved when the sheet
  /// closes, however it closes.
  bool _dontAsk = false;
  late final AppState _state;

  @override
  void initState() {
    super.initState();
    _state = context.read<AppState>();
    _loadFiles();
  }

  @override
  void dispose() {
    if (widget.afterAdd && _dontAsk) {
      unawaited(_state.setAskShareAfterAdd(false).catchError((_) {}));
    }
    super.dispose();
  }

  Future<void> _loadFiles() async {
    try {
      final files = await context
          .read<AppState>()
          .loadAttachments(widget.record.id, record: widget.record);
      if (!mounted) return;
      setState(() => _files = files);
    } catch (_) {
      if (mounted) setState(() => _files = const []);
    }
  }

  /// Records connected to this one (e.g. a property's insurance and loan),
  /// which can be shared alongside it.
  late final List<Record> _connected = context
      .read<AppState>()
      .connectedRecords(widget.record.id)
      .where((r) => r.fields.isNotEmpty)
      .toList();
  // Linked entries are shared too, with all their details.
  String _purpose = '';
  bool _saving = false;
  String? _error;

  /// Why Share can't be pressed yet, or null when it can.
  String? get _blocked => _fields.isEmpty
      ? null // the hint above explains it
      : _personIds.isEmpty
          ? 'Choose who to share with'
          : null;

  Future<void> _submit() async {
    if (_blocked case final reason?) {
      setState(() => _error = reason);
      return;
    }
    final state = context.read<AppState>();
    final people = [
      for (final c in state.contacts)
        if (_personIds.contains(c.id)) c,
    ];
    // First share with someone not confirmed yet: offer to confirm (ADR-007),
    // person by person; anyone not confirmed or cancelled is left out.
    final title = widget.record.title.isEmpty ? 'this' : widget.record.title;
    final go = <ContactItem>[];
    for (final c in people) {
      if (await confirmBeforeSharing(context, c.email, what: title)) go.add(c);
      if (!mounted) return;
    }
    if (go.isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final done = <ContactItem>[];
      final notDone = <ContactItem>[];
      var connectedFailed = 0;
      for (final c in go) {
        try {
          await state.shareRecord(
            record: widget.record,
            email: c.email,
            fieldKeys: _fields,
            // Shared until they stop it: no end date.
            expiresAt: null,
            purpose: _purpose,
            // Files still loading: leave them out rather than guess.
            files: _files ?? const <AttachmentItem>[],
          );
        } on ApiException {
          notDone.add(c);
          continue;
        }
        done.add(c);
        final failed = await state.shareConnectedRecords(
          connected: _connected,
          email: c.email,
          expiresAt: null,
          fieldKeys: {
            for (final r in _connected)
              r.id: [for (final f in r.fields) f.fieldKey],
          },
        );
        connectedFailed += failed.length;
      }
      if (!mounted) return;
      if (done.isEmpty) {
        setState(() {
          _saving = false;
          _error = 'Could not share. Try again.';
        });
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, true);
      String names(List<ContactItem> cs) =>
          cs.map((c) => c.displayName.split(' ').first).join(', ');
      messenger.showSnackBar(SnackBar(
        content: Text([
          'Shared with ${names(done)}.',
          if (notDone.isNotEmpty) "Couldn't share with ${names(notDone)}.",
          if (connectedFailed > 0)
            "$connectedFailed connected ${connectedFailed == 1 ? 'entry' : 'entries'} "
                "couldn't be shared — open them to share again.",
        ].join(' ')),
      ));
    } on ApiException catch (e) {
      setState(() {
        _saving = false;
        _error = e.statusCode == 429
            ? 'Too many tries. Please wait a while.'
            : e.message;
      });
    } on StateError catch (e) {
      // The account's encryption key isn't loaded on this device.
      debugPrint('Share failed: $e');
      setState(() {
        _saving = false;
        _error = "This device can't open your encrypted details yet. "
            'Sign out and sign in again on this device, then retry.';
      });
    } catch (e, stack) {
      debugPrint('Share failed: $e\n$stack');
      setState(() {
        _saving = false;
        _error =
            kDebugMode ? 'Could not share: $e' : 'Could not share. Try again.';
      });
    }
  }

  /// Adds someone to People from here; they come back already ticked.
  Future<void> _addPerson() async {
    final c = await showAddPersonSheet(context);
    if (c == null || !mounted) return;
    setState(() {
      if (c.canShare) _personIds.add(c.id);
      _error = null;
    });
  }

  /// Family members and trusted contacts; only they can be chosen. Several
  /// can be ticked, and someone new can be added without leaving.
  List<Widget> _peopleChoices(BuildContext context) {
    final state = context.watch<AppState>();
    final afterAdd = widget.afterAdd;
    // Just added: family members only (trusted contacts stay on the
    // record's Share button).
    final people = afterAdd
        ? state.contacts.where((c) => c.isFamily).toList()
        : state.contacts;
    // Only the family's owner adds people (ADR-011).
    final canAdd = state.activeFamily?.isOwner ?? true;
    // Members see the owner on their people list as "Family owner".
    final owner = state.contacts
            .where((c) => c.isMemberEntry && c.relationship == 'Family owner')
            .firstOrNull
            ?.displayName ??
        '';
    final Widget add;
    if (canAdd) {
      add = Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('share-add-person'),
          onPressed: _addPerson,
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: Text(!afterAdd
              ? 'Add a person'
              : people.isEmpty
                  ? 'Add a family member'
                  : 'Add more members'),
        ),
      );
    } else if (afterAdd) {
      add = Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(
          'Ask ${owner.isEmpty ? "the family's owner" : owner} to add more '
          'people.',
          style: const TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
        ),
      );
    } else {
      add = const SizedBox.shrink();
    }
    if (people.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            afterAdd
                ? "You haven't added any family members yet. Add one to "
                    'share this with them.'
                : 'You can only share with people you have added. Add a '
                    'family member or trusted contact to share with them.',
          ),
        ),
        add,
      ];
    }
    return [
      Column(children: [
          for (final c in people)
            if (_grantFor(c) case final grant?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(Icons.check_circle, color: Color(0xFF1E8E3E)),
                ),
                title: Text(
                  c.relationship.isEmpty
                      ? c.displayName
                      : '${c.displayName} · ${c.relationship}',
                ),
                subtitle: Text('${c.email} · Has access'),
                trailing: _removingId == grant.id
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : TextButton(
                        onPressed: () => _removeAccess(c, grant),
                        child: const Text('Remove access'),
                      ),
              )
            else
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _personIds.contains(c.id),
                onChanged: c.canShare
                    ? (on) => setState(() {
                          on == true
                              ? _personIds.add(c.id)
                              : _personIds.remove(c.id);
                          _error = null;
                        })
                    : null,
                secondary: CircleAvatar(
                  radius: 18,
                  backgroundColor: avatarColorFor(c.email),
                  child: Text(
                    c.initials,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
                title: Text(
                  c.relationship.isEmpty
                      ? c.displayName
                      : '${c.displayName} · ${c.relationship}',
                ),
                subtitle: Text(
                  c.canShare ? c.email : '${c.email} · Not on Tijori yet',
                ),
              ),
        ]),
      add,
    ];
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.afterAdd
                  ? 'Share ${widget.record.title.trim().isEmpty ? 'this' : '"${widget.record.title.trim()}"'} '
                      'with your family?'
                  : 'Share this record',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            if (widget.afterAdd)
              const Text(
                'Only you can see it until you share it.',
                style: TextStyle(fontSize: 13),
              ),
            const Text(
              'Nothing is emailed — it appears in their app under '
              'Inbox → Shared with you.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 14),
            const Text('Share with',
                style: TextStyle(fontWeight: FontWeight.w600)),
            ..._peopleChoices(context),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            // Just added: kept short (purpose "Not stated"; every detail is
            // shared, as on the Share button).
            if (!widget.afterAdd) ...[
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: _purpose,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Why are you sharing it?',
                  isDense: true,
                ),
                items: [
                  for (final (code, label) in sharePurposes)
                    DropdownMenuItem(value: code, child: Text(label)),
                ],
                onChanged: (v) => setState(() => _purpose = v ?? ''),
              ),
              const SizedBox(height: 14),
              const Text('Details they can see',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              if (_fields.isEmpty)
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF8E7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Add details to this record first — only details '
                        'can be shared, not the title alone.',
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.pop(context, _addDetails),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Add details'),
                      ),
                    ],
                  ),
                ),
              // Every detail is shared: listed, not chosen.
              for (final f in _fields)
                ListTile(
                  key: ValueKey('share-detail-$f'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.check, size: 18),
                  title: Text(f),
                ),
            ],
            if (_files == null || _files!.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('Files they can see',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const Text(
                'They can view these inside Tijori only — no saving or '
                'sending on. New files you add are shared with them too.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
              ),
              if (_files == null)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else
                for (final f in _files!)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(attachmentIcon(f.mimeType), size: 20),
                    title: Text(f.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(f.sizeLabel),
                  ),
              // ADR-020: Office files can leave Tijori on their phone.
              if (_files != null &&
                  _files!.any((f) => f.isOffice))
                Container(
                  key: const ValueKey('share-office-note'),
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF4E5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(shareOfficeNote,
                      style: TextStyle(fontSize: 12.5)),
                ),
            ],
            if (_connected.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('Connected information',
                  style: TextStyle(fontWeight: FontWeight.w600)),
              const Text(
                'Linked to this record. These are shared too, with all their '
                'details.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
              ),
              for (final r in _connected)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    ConnectedInformationRegistry.iconForCategory(
                      _categoryIcon(context, r.category),
                    ),
                  ),
                  title: Text(_recordName(context, r)),
                  subtitle: Text(
                    [
                      context.read<AppState>().categoryName(r.category),
                      r.subtype,
                    ].where((s) => s.isNotEmpty).join(' → '),
                  ),
                ),
            ],
            const SizedBox(height: 8),
            // The share-review notice (ADR-015): each share is recorded
            // against this exact text.
            const Text(
              shareReviewNotice,
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 14),
            if (widget.afterAdd)
              CheckboxListTile(
                key: const ValueKey('share-dont-ask'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _dontAsk,
                onChanged: (v) => setState(() => _dontAsk = v ?? false),
                title: const Text("Don't ask me after adding a record"),
                subtitle: const Text('You can turn this back on in Account.'),
              ),
            Row(
              children: [
                if (widget.afterAdd) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      child: const Text('Not now'),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton(
                    onPressed: _saving || _fields.isEmpty || _blocked != null
                        ? null
                        : _submit,
                    child: Text(_saving
                        ? 'Sharing…'
                        : _personIds.length > 1
                            ? 'Share with ${_personIds.length} people'
                            : 'Share'),
                  ),
                ),
              ],
            ),
            if (!_saving && _blocked != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _blocked!,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(color: TijoriTheme.muted, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GrantSheet extends StatefulWidget {
  const _GrantSheet({required this.grant});

  final ShareGrantItem grant;

  @override
  State<_GrantSheet> createState() => _GrantSheetState();
}

class _GrantSheetState extends State<_GrantSheet> {
  bool _busy = false;
  late final bool _hasConnected = context
      .read<AppState>()
      .connectedRecords(widget.grant.recordId)
      .isNotEmpty;
  late bool _alsoConnected = _hasConnected;

  Future<void> _revoke() async {
    setState(() => _busy = true);
    try {
      final state = context.read<AppState>();
      await state.revokeShare(widget.grant.id);
      if (_alsoConnected) {
        await state.revokeConnectedShares(
          widget.grant.recordId,
          widget.grant.email,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not stop sharing. Try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.grant;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: avatarColorFor(g.email),
                  child: Text(g.initials,
                      style: const TextStyle(color: Colors.white)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(g.email,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('Can see',
                style: TextStyle(fontWeight: FontWeight.w600)),
            Text(g.fields.join(', ')),
            if (g.files.isNotEmpty)
              Text(
                '${g.files.length} ${g.files.length == 1 ? 'file' : 'files'} '
                '(view only)',
              ),
            // New shares have no end date; older ones may still have one.
            if (g.expiresAt != null) ...[
              const SizedBox(height: 8),
              Text(
                'Until ${DateFormat('d MMM yyyy').format(g.expiresAt!)}',
                style: const TextStyle(color: TijoriTheme.muted),
              ),
            ],
            if (_hasConnected)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _alsoConnected,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _alsoConnected = v ?? false),
                title: const Text(
                  'Also stop sharing its connected information',
                ),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _revoke,
                icon: const Icon(Icons.person_remove_outlined),
                label: Text(_busy ? 'Stopping…' : 'Stop sharing'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Read-only view of a record someone shared with me, with the connected
/// information (insurance, loan, bills…) that was shared along with it.
class SharedRecordScreen extends StatefulWidget {
  const SharedRecordScreen({super.key, required this.item});

  final SharedWithMeItem item;

  @override
  State<SharedRecordScreen> createState() => _SharedRecordScreenState();
}

class _SharedRecordScreenState extends State<SharedRecordScreen> {
  Map<String, String>? _values;
  List<SharedConnection>? _connections;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    try {
      final values = await state.openSharedRecord(widget.item.recordId);
      if (mounted) setState(() => _values = values);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'This is no longer shared with you.');
      }
      return;
    }
    try {
      final connections =
          await state.loadSharedConnections(widget.item.recordId);
      if (mounted) setState(() => _connections = connections);
    } catch (_) {
      if (mounted) setState(() => _connections = const []);
    }
  }

  /// "Building & home insurance" for a property's cover, otherwise the
  /// connected record's category.
  String _label(SharedConnection c) {
    final state = context.read<AppState>();
    final topics = ConnectedInformationRegistry.topicsFor(
      widget.item.category,
      state.categories,
    );
    for (final t in topics) {
      if (t.relationship == c.relationship) return t.label;
    }
    return state.categoryName(c.record.category);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final state = context.read<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: Text(item.title.isEmpty
            ? state.categoryName(item.category)
            : item.title),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: avatarColorFor(item.sharedBy),
                child: Text(
                  emailInitials(item.sharedBy),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              title: Text('Shared by ${item.sharedBy}'),
              subtitle: Text(
                [
                  if (item.familyName.isNotEmpty) 'From ${item.familyName} family',
                  [state.categoryName(item.category), item.subtype]
                      .where((s) => s.isNotEmpty)
                      .join(' → '),
                  if (item.expiresAt != null)
                    'until ${DateFormat('d MMM yyyy').format(item.expiresAt!)}',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.visibility_outlined,
                  color: TijoriTheme.muted),
            ),
          ),
          if (_error != null)
            Text(_error!)
          else if (_values == null)
            const Center(child: CircularProgressIndicator())
          else ...[
            if (_values!.isEmpty)
              const Text('No details were shared from this record.',
                  style: TextStyle(color: TijoriTheme.muted))
            else
              RecordDetailsView(values: _values!),
            const SizedBox(height: 16),
            SharedFilesSection(
              recordId: item.recordId,
              sharedBy: item.sharedBy,
            ),
            const SizedBox(height: 16),
            if (_connections == null)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_connections!.isNotEmpty) ...[
              const Text(
                'Connected information',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Linked to this record and shared with you too.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              for (final c in _connections!) _ConnectionCard(
                label: _label(c),
                connection: c,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({required this.label, required this.connection});

  final String label;
  final SharedConnection connection;

  @override
  Widget build(BuildContext context) {
    final record = connection.record;
    final state = context.read<AppState>();
    final name = record.title.isEmpty
        ? state.categoryName(record.category)
        : record.title;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF4FD),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              ConnectedInformationRegistry.iconForCategory(
                _categoryIcon(context, record.category),
              ),
              color: TijoriTheme.accent,
              size: 20,
            ),
          ),
          title: Text(label,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(name),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          children: [
            for (final e in connection.values.entries)
              DetailRow(field: e.key, value: e.value),
          ],
        ),
      ),
    );
  }
}

String _recordName(BuildContext context, Record r) => r.title.isEmpty
    ? context.read<AppState>().categoryName(r.category)
    : r.title;

String _categoryIcon(BuildContext context, String categoryId) {
  for (final c in context.read<AppState>().categories) {
    if (c.id == categoryId) return c.icon;
  }
  return '';
}

/// Records in the active family that other members shared with me, each
/// marked with who shared it. Opens the read-only shared view.
class SharedInFamilyList extends StatelessWidget {
  const SharedInFamilyList({super.key, required this.records});

  final List<Record> records;

  @override
  Widget build(BuildContext context) {
    if (records.isEmpty) return const SizedBox.shrink();
    final state = context.watch<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        const Text(
          'Shared with you by family members',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        const Text(
          'Only the details they chose. You can view these but not change '
          'them.',
          style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
        ),
        const SizedBox(height: 10),
        for (final r in records)
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: avatarColorFor(r.ownerName),
                child: Text(
                  emailInitials(r.ownerName),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
              title: Text(_recordName(context, r)),
              subtitle: Text(
                [
                  state.categoryName(r.category),
                  if (r.subtype.isNotEmpty) r.subtype,
                  'Shared by ${r.ownerName}',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.visibility_outlined,
                  color: TijoriTheme.muted),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SharedRecordScreen(
                    item: SharedWithMeItem.fromRecord(
                      r,
                      familyName: state.activeFamily?.name ?? '',
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// "Shared with you", grouped by the family each record comes from, with
/// connected entries (a property's insurance, loan…) nested under the
/// record they belong to.
class SharedWithYouList extends StatefulWidget {
  const SharedWithYouList({super.key, required this.items});

  final List<SharedWithMeItem> items;

  @override
  State<SharedWithYouList> createState() => _SharedWithYouListState();
}

class _SharedWithYouListState extends State<SharedWithYouList> {
  /// record id -> ids of shared records connected under it.
  Map<String, List<String>> _children = {};
  String? _family; // filter; null = all

  @override
  void initState() {
    super.initState();
    _loadLinks();
  }

  @override
  void didUpdateWidget(SharedWithYouList old) {
    super.didUpdateWidget(old);
    if (old.items != widget.items) _loadLinks();
  }

  Future<void> _loadLinks() async {
    final state = context.read<AppState>();
    final ids = {for (final i in widget.items) i.recordId};
    final children = <String, List<String>>{};
    await Future.wait([
      for (final item in widget.items)
        state.loadRecordLinks(item.recordId).then((links) {
          for (final l in links) {
            // Links point from the main record to its connected entries.
            if (l.fromRecord == item.recordId && ids.contains(l.toRecord)) {
              children.putIfAbsent(item.recordId, () => []).add(l.toRecord);
            }
          }
        }).catchError((_) {}),
    ]);
    if (mounted) setState(() => _children = children);
  }

  void _open(SharedWithMeItem item) => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => SharedRecordScreen(item: item)),
      );

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final byId = {for (final i in widget.items) i.recordId: i};
    final nested = {for (final c in _children.values) ...c};

    final families = <String, List<SharedWithMeItem>>{};
    for (final item in widget.items) {
      if (nested.contains(item.recordId)) continue;
      final name = item.familyName.isEmpty ? 'Other' : item.familyName;
      families.putIfAbsent(name, () => []).add(item);
    }
    final shown = _family == null || !families.containsKey(_family)
        ? families.keys.toList()
        : [_family!];

    String name(SharedWithMeItem i) =>
        i.title.isNotEmpty
            ? i.title
            : i.subtype.isNotEmpty
                ? i.subtype
                : state.categoryName(i.category);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (families.length > 1) ...[
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('All'),
                selected: _family == null,
                onSelected: (_) => setState(() => _family = null),
              ),
              for (final f in families.keys)
                ChoiceChip(
                  label: Text(f),
                  selected: _family == f,
                  onSelected: (_) => setState(() => _family = f),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        for (final family in shown) ...[
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 6),
            child: Row(
              children: [
                const Icon(Icons.home_work_outlined,
                    size: 18, color: TijoriTheme.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    family == 'Other' ? 'Other' : '$family family',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  'shared by ${{
                    for (final i in families[family]!) i.sharedBy
                  }.join(', ')}',
                  style: const TextStyle(
                      color: TijoriTheme.muted, fontSize: 12.5),
                ),
              ],
            ),
          ),
          Card(
            child: Column(
              children: [
                for (final item in families[family]!) ...[
                  ListTile(
                    leading: Icon(
                      ConnectedInformationRegistry.iconForCategory(
                        _categoryIcon(context, item.category),
                      ),
                      color: TijoriTheme.accent,
                    ),
                    title: Text(name(item)),
                    subtitle: Text(
                      [
                        state.categoryName(item.category),
                        '${item.fields.length} '
                            '${item.fields.length == 1 ? 'detail' : 'details'}',
                        if (item.expiresAt != null)
                          'until ${DateFormat('d MMM yyyy').format(item.expiresAt!)}',
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(item),
                  ),
                  for (final childId in _children[item.recordId] ?? const [])
                    if (byId[childId] case final child?)
                      ListTile(
                        dense: true,
                        contentPadding:
                            const EdgeInsets.only(left: 56, right: 16),
                        leading: const Icon(Icons.subdirectory_arrow_right,
                            size: 18, color: TijoriTheme.muted),
                        title: Text(name(child)),
                        subtitle:
                            Text('${state.categoryName(child.category)} · connected'),
                        onTap: () => _open(child),
                      ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// [connected] was just added or linked to [source]. If [source] is shared
/// with anyone, ask whether they should see [connected] too — nobody is
/// ticked, so nothing is shared unless the user chooses.
Future<void> offerToShareConnected(
  BuildContext context, {
  required Record source,
  required Record connected,
  required String what,
}) async {
  final state = context.read<AppState>();
  final List<ShareGrantItem> grants;
  try {
    grants = await state.loadRecordShares(source.id);
  } catch (_) {
    return;
  }
  if (grants.isEmpty || !context.mounted) return;
  final chosen = <String>{};
  final sourceName = _recordName(context, source);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('Share this too?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$sourceName is shared with these people. Tick anyone who '
                'should also see this ${what.toLowerCase()} entry.'),
            const SizedBox(height: 8),
            for (final g in grants)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: chosen.contains(g.id),
                onChanged: (v) => setLocal(
                  () => v == true ? chosen.add(g.id) : chosen.remove(g.id),
                ),
                title: Text(g.email),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Share'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || chosen.isEmpty || !context.mounted) return;
  var failed = 0;
  for (final g in grants.where((g) => chosen.contains(g.id))) {
    final missed = await state.shareConnectedRecords(
      connected: [connected],
      email: g.email,
      expiresAt: g.expiresAt,
    );
    failed += missed.length;
  }
  if (failed > 0 && context.mounted) {
    final who = failed == 1 ? 'person' : 'people';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text("Saved, but couldn't share it with $failed $who. "
          'Share it from the record.'),
    ));
  }
}
