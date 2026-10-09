import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/contact_models.dart';
import '../models/models.dart';
import '../models/share_models.dart';
import '../screens/people_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';

const _avatarColors = [
  Color(0xFF245BC1),
  Color(0xFF1E8E3E),
  Color(0xFFB26A00),
  Color(0xFF8E24AA),
  Color(0xFF00838F),
  Color(0xFFC5221F),
];

Color _colorFor(String email) => _avatarColors[
    email.codeUnits.fold<int>(0, (a, b) => a + b) % _avatarColors.length];

/// "Shared with" row on a record: one initials circle per person, plus a
/// Share button. Hidden for people who can't manage sharing.
class SharedWithBar extends StatefulWidget {
  const SharedWithBar({super.key, required this.record});

  final Record record;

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
    final shared = await showModalBottomSheet<bool>(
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
    if (shared == true) await _load();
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
                                backgroundColor: _colorFor(g.email),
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

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.record,
    required this.existing,
    required this.onAccessChanged,
  });

  final Record record;

  /// People who already have access to this record.
  final List<ShareGrantItem> existing;

  /// Called after access is removed, so the record's initials refresh.
  final Future<void> Function() onAccessChanged;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  ContactItem? _person;
  late final List<ShareGrantItem> _granted = [...widget.existing];
  String? _removingId;

  ShareGrantItem? _grantFor(ContactItem c) => _granted
      .where((g) => g.email.toLowerCase() == c.email.toLowerCase())
      .firstOrNull;

  Future<void> _removeAccess(ContactItem c, ShareGrantItem grant) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("Remove ${c.displayName}'s access?"),
        content: const Text(
          'They will no longer see this record. You can share it with them '
          'again later.',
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
    );
    if (ok != true || !mounted) return;
    setState(() => _removingId = grant.id);
    try {
      await context.read<AppState>().revokeShare(grant.id);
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

  late final List<String> _fields = [
    for (final f in widget.record.fields) f.fieldKey,
  ];
  late final Set<String> _chosen = {..._fields};
  DateTime? _expires;
  bool _saving = false;
  String? _error;

  Future<void> _submit() async {
    final person = _person;
    if (person == null) {
      setState(() => _error = 'Choose who to share with');
      return;
    }
    final email = person.email;
    if (_chosen.isEmpty) {
      setState(() => _error = 'Choose at least one detail to share');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await context.read<AppState>().shareRecord(
            record: widget.record,
            email: email,
            fieldKeys: _fields.where(_chosen.contains).toList(),
            expiresAt: _expires,
          );
      if (mounted) Navigator.pop(context, true);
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

  /// Family members and trusted contacts; only they can be chosen.
  List<Widget> _peopleChoices(BuildContext context) {
    final people = context.watch<AppState>().contacts;
    if (people.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'Add family members or trusted contacts first — you can only '
            'share with people you have added.',
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PeopleScreen()),
            ),
            icon: const Icon(Icons.group_add_outlined),
            label: const Text('Add people'),
          ),
        ),
      ];
    }
    return [
      RadioGroup<String>(
        groupValue: _person?.id,
        onChanged: (id) => setState(() {
          _person = people.firstWhere((c) => c.id == id);
          _error = null;
        }),
        child: Column(children: [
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
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                value: c.id,
                enabled: c.canShare,
                secondary: CircleAvatar(
                  radius: 18,
                  backgroundColor: _colorFor(c.email),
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
      ),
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
            const Text(
              'Share this record',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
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
            const SizedBox(height: 14),
            const Text('Details they can see',
                style: TextStyle(fontWeight: FontWeight.w600)),
            if (_fields.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('This record has no details to share yet.'),
              ),
            for (final f in _fields)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _chosen.contains(f),
                onChanged: (v) => setState(
                  () => v == true ? _chosen.add(f) : _chosen.remove(f),
                ),
                title: Text(f),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final now = DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate:
                            _expires ?? now.add(const Duration(days: 30)),
                        firstDate: now,
                        lastDate: DateTime(now.year + 10),
                        helpText: 'Stop sharing after',
                      );
                      if (picked != null) setState(() => _expires = picked);
                    },
                    icon: const Icon(Icons.timer_outlined),
                    label: Text(
                      _expires == null
                          ? 'No end date'
                          : 'Until ${DateFormat('d MMM yyyy').format(_expires!)}',
                    ),
                  ),
                ),
                if (_expires != null)
                  IconButton(
                    tooltip: 'No end date',
                    onPressed: () => setState(() => _expires = null),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Details are re-encrypted for them on this phone. Details you '
              'add later stay private unless you share again.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _saving || _fields.isEmpty ? null : _submit,
              child: Text(_saving ? 'Sharing…' : 'Share'),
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

  Future<void> _revoke() async {
    setState(() => _busy = true);
    try {
      await context.read<AppState>().revokeShare(widget.grant.id);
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
                  backgroundColor: _colorFor(g.email),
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
            const SizedBox(height: 8),
            Text(
              g.expiresAt == null
                  ? 'No end date'
                  : 'Until ${DateFormat('d MMM yyyy').format(g.expiresAt!)}',
              style: const TextStyle(color: TijoriTheme.muted),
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

/// Read-only view of a record someone shared with me.
class SharedRecordScreen extends StatefulWidget {
  const SharedRecordScreen({super.key, required this.item});

  final SharedWithMeItem item;

  @override
  State<SharedRecordScreen> createState() => _SharedRecordScreenState();
}

class _SharedRecordScreenState extends State<SharedRecordScreen> {
  Map<String, String>? _values;
  String? _error;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().openSharedRecord(widget.item.recordId).then((v) {
      if (mounted) setState(() => _values = v);
    }).catchError((_) {
      if (mounted) {
        setState(() => _error = 'This is no longer shared with you.');
      }
    });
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
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Shared by ${item.sharedBy} · ${state.categoryName(item.category)}',
            style: const TextStyle(color: TijoriTheme.muted),
          ),
          const SizedBox(height: 14),
          if (_error != null)
            Text(_error!)
          else if (_values == null)
            const Center(child: CircularProgressIndicator())
          else
            Card(
              child: Column(
                children: [
                  for (final e in _values!.entries)
                    ListTile(
                      title: Text(e.key,
                          style: const TextStyle(
                              fontSize: 13, color: TijoriTheme.muted)),
                      subtitle: Text(e.value,
                          style: const TextStyle(
                              fontSize: 15, color: TijoriTheme.ink)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
