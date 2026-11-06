import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../models/contact_models.dart';
import '../models/models.dart';
import '../models/share_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/share_widgets.dart';
import 'confirm_person_screen.dart';
import 'people_screen.dart';

const _danger = Color(0xFFC5221F);
const _ok = Color(0xFF1E8E3E);

String _first(ContactItem c) => c.displayName.split(' ').first;

/// A person's initials on their colour (the same colour wherever they
/// appear).
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.contact, this.radius = 20});

  final ContactItem contact;
  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: radius,
        backgroundColor: avatarColorFor(contact.email),
        child: Text(
          contact.initials,
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: radius * 0.7,
          ),
        ),
      );
}

/// Where things stand with a person, in a few words: not on Tijori yet,
/// confirmed, not confirmed, or sharing paused (ADR-007).
class PersonStatus extends StatelessWidget {
  const PersonStatus({super.key, required this.contact});

  final ContactItem contact;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final confirm = state.confirmStateOf(contact);
    final (icon, text, color) = switch (confirm) {
      // Confirming is switched off for now (features.dart): no "confirmed"
      // or "not confirmed", only whether they are on Tijori.
      ConfirmState.confirmed ||
      ConfirmState.notConfirmed when !confirmPeopleEnabled =>
        (Icons.check_circle_outline, 'On Tijori', _ok),
      ConfirmState.notOnTijori => (
          Icons.hourglass_empty,
          'Not on Tijori yet',
          TijoriTheme.muted,
        ),
      ConfirmState.confirmed => (
          Icons.verified_outlined,
          confirmBadge(state, contact) ?? 'Confirmed',
          _ok,
        ),
      ConfirmState.paused => (
          Icons.gpp_maybe_outlined,
          'Sharing paused — confirm again',
          _danger,
        ),
      ConfirmState.notConfirmed => (
          Icons.info_outline,
          'Not confirmed yet',
          const Color(0xFFB26A00),
        ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}

/// One person on the People list: confirm them, private notes, what is
/// shared with them, and removing them, each as a clearly labelled action.
/// Confirming and private notes are switched off for now (features.dart).
class PersonScreen extends StatefulWidget {
  const PersonScreen({super.key, required this.contactId});

  final String contactId;

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  /// (record, grant) for each of my records shared with this person.
  Future<List<(Record, ShareGrantItem)>>? _shared;
  String? _removingGrant;

  ContactItem? get _contact => context
      .read<AppState>()
      .contacts
      .where((c) => c.id == widget.contactId)
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    _loadShared();
  }

  void _loadShared() {
    final c = _contact;
    if (c == null) return;
    final state = context.read<AppState>();
    final mine = [
      for (final r in state.records)
        if (r.ownerUserId == state.userId) r,
    ];
    final email = c.email.toLowerCase();
    setState(() {
      _shared = Future.wait([
        for (final r in mine)
          state
              .loadRecordShares(r.id)
              .then((gs) => [
                    for (final g in gs)
                      if (g.email.toLowerCase() == email) (r, g),
                  ])
              .catchError((_) => <(Record, ShareGrantItem)>[]),
      ]).then((lists) => [for (final l in lists) ...l]);
    });
  }

  Future<void> _removeAccess(ContactItem c, Record r, ShareGrantItem g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("Remove ${_first(c)}'s access?"),
        content: Text(
          '${_first(c)} will no longer see "${_recordTitle(r)}". You can '
          'share it again later.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove access')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _removingGrant = g.id);
    try {
      await context.read<AppState>().revokeShare(g.id);
      if (!mounted) return;
      _removingGrant = null;
      _loadShared();
    } catch (_) {
      if (!mounted) return;
      setState(() => _removingGrant = null);
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove access. Try again.')));
    }
  }

  Future<void> _removePerson(ContactItem c) async {
    final n = c.recordsAdded;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${c.displayName} from People?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_first(c)} will stop seeing everything you shared with them '
              'in this family. Your records stay as they are, and you can add '
              'them again later.',
            ),
            if (n > 0) ...[
              const SizedBox(height: 12),
              Text(
                "${_first(c)}'s $n ${n == 1 ? 'record' : 'records'} in this "
                'family will be permanently deleted. This cannot be undone.',
                style: const TextStyle(
                    color: _danger, fontWeight: FontWeight.w600),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<AppState>().removeContact(c);
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(
          SnackBar(content: Text('${c.displayName} removed from People')));
    } catch (_) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not remove. Try again.')));
    }
  }

  String _recordTitle(Record r) => r.title.isNotEmpty
      ? r.title
      : context.read<AppState>().categoryName(r.category);

  Widget _section(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  List<Widget> _confirm(AppState state, ContactItem c) {
    void open() => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ConfirmPersonScreen(contact: c)));
    return switch (state.confirmStateOf(c)) {
      ConfirmState.notOnTijori => [
          Text(
            "${_first(c)} can receive records once they sign up for Tijori "
            'with ${c.email}.',
            style: const TextStyle(color: TijoriTheme.muted),
          ),
        ],
      ConfirmState.confirmed => [
          PersonStatus(contact: c),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => showConfirmedInfo(context, c),
              child: const Text('What this means'),
            ),
          ),
        ],
      ConfirmState.paused => [
          Text(
            "${_first(c)}'s security key changed, so sharing with them is "
            'paused until you confirm it is really them.',
            style: const TextStyle(color: _danger),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: open,
              icon: const Icon(Icons.gpp_maybe_outlined),
              label: const Text('Confirm again'),
            ),
          ),
        ],
      ConfirmState.notConfirmed => [
          Text(
            "Takes 30 seconds, together or on a call. It makes sure what you "
            "share reaches only ${_first(c)}'s phone.",
            style: const TextStyle(color: TijoriTheme.muted),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: open,
              icon: const Icon(Icons.verified_user_outlined),
              label: Text("Confirm it's really ${_first(c)}"),
            ),
          ),
        ],
    };
  }

  List<Widget> _notes(AppState state, ContactItem c) {
    final d = state.contactDetails[c.id];
    final lines = [
      if (d != null && d.phone.isNotEmpty) 'Phone: ${d.phone}',
      if (d != null && d.notes.isNotEmpty) d.notes,
    ];
    return [
      Text(
        lines.isEmpty
            ? 'Phone, notes, fee and days — only you can read them.'
            : lines.join('\n'),
        style: TextStyle(
            color: lines.isEmpty ? TijoriTheme.muted : null, height: 1.4),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => showContactDetailsSheet(context, c),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label:
              Text(lines.isEmpty ? 'Add private notes' : 'Edit private notes'),
        ),
      ),
    ];
  }

  List<Widget> _sharedList(ContactItem c) => [
        FutureBuilder<List<(Record, ShareGrantItem)>>(
          future: _shared,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              );
            }
            final shared = snap.data ?? const [];
            if (shared.isEmpty) {
              return const Text('Nothing shared with them in this family yet.',
                  style: TextStyle(color: TijoriTheme.muted));
            }
            return Column(
              children: [
                for (final (r, g) in shared)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.description_outlined),
                    title: Text(_recordTitle(r),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      g.fields.length == 1
                          ? '1 detail'
                          : '${g.fields.length} details',
                    ),
                    trailing: _removingGrant == g.id
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : TextButton(
                            onPressed: () => _removeAccess(c, r, g),
                            child: const Text('Remove access'),
                          ),
                  ),
              ],
            );
          },
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    // Only the family's owner manages its people (ADR-011).
    final owner = state.activeFamily?.isOwner ?? true;
    final c = state.contacts.where((c) => c.id == widget.contactId).firstOrNull;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('This person is no longer in People.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(c.displayName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  PersonAvatar(contact: c, radius: 28),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.displayName,
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (c.relationship.isNotEmpty) c.relationship,
                            c.isFamily ? 'Family member' : 'Trusted contact',
                          ].join(' · '),
                          style: const TextStyle(color: TijoriTheme.muted),
                        ),
                        Text(c.email,
                            style: const TextStyle(color: TijoriTheme.muted)),
                        const SizedBox(height: 6),
                        PersonStatus(contact: c),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // The confirm step is switched off for now (features.dart), but
          // the safeguard still pauses sharing if their key changes, and
          // this is where that is cleared.
          if (confirmPeopleEnabled)
            _section("Confirm it's really ${_first(c)}", _confirm(state, c))
          else if (state.confirmStateOf(c) == ConfirmState.paused)
            _section('Sharing paused', _confirm(state, c)),
          if (owner && privateNotesEnabled)
            _section('Private notes', _notes(state, c)),
          _section('Shared with ${_first(c)}', _sharedList(c)),
          if (owner) ...[
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _danger,
                side: const BorderSide(color: _danger),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: () => _removePerson(c),
              icon: const Icon(Icons.person_remove_outlined),
              label: const Text('Remove from People'),
            ),
            const SizedBox(height: 8),
            Text(
              'Removing ${_first(c)} stops all sharing with them in this '
              'family.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: TijoriTheme.muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
