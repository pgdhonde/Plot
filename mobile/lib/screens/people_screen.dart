import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/contact_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'confirm_person_screen.dart';

/// Family members and trusted contacts. Records can only be shared with
/// people on this list; adding someone gives them no access by itself.
///
/// With [onboarding], shown right after the family is created, with a
/// Continue / Skip button instead of a back arrow.
class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key, this.onboarding = false});

  final bool onboarding;

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  @override
  void initState() {
    super.initState();
    context.read<AppState>().loadContacts();
  }

  Future<void> _add(String relation) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: _AddPersonSheet(relation: relation),
      ),
    );
  }

  Future<void> _remove(ContactItem c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${c.displayName}?'),
        content: const Text(
          'Anything you shared with them from this family stops being '
          'visible to them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().removeContact(c);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove. Try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = context.watch<AppState>().contacts;
    final family = contacts.where((c) => c.isFamily).toList();
    final trusted = contacts.where((c) => !c.isFamily).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.onboarding ? 'Add your people' : 'People'),
        automaticallyImplyLeading: !widget.onboarding,
      ),
      bottomNavigationBar: widget.onboarding
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(contacts.isEmpty ? 'Skip for now' : 'Continue'),
                ),
              ),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            widget.onboarding
                ? 'Who might need your family information one day? Add them '
                    'now so you can share records with them in one tap.'
                : 'You can share records only with the people here.',
            style: const TextStyle(color: TijoriTheme.muted, height: 1.4),
          ),
          const SizedBox(height: 4),
          const Text(
            'Adding someone shares nothing by itself — you choose what to '
            'share, record by record.',
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
          ),
          const SizedBox(height: 16),
          _Section(
            title: 'Family members',
            empty: 'Spouse, parents, children…',
            people: family,
            onAdd: () => _add('family'),
            onRemove: _remove,
          ),
          const SizedBox(height: 16),
          _Section(
            title: 'Trusted contacts',
            empty: 'Lawyer, CA, financial adviser, a close friend…',
            people: trusted,
            onAdd: () => _add('trusted'),
            onRemove: _remove,
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.empty,
    required this.people,
    required this.onAdd,
    required this.onRemove,
  });

  final String title;
  final String empty;
  final List<ContactItem> people;
  final VoidCallback onAdd;
  final void Function(ContactItem) onRemove;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
              label: const Text('Add'),
            ),
          ],
        ),
        Card(
          child: people.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    empty,
                    style: const TextStyle(color: TijoriTheme.muted),
                  ),
                )
              : Column(
                  children: [
                    for (final c in people)
                      ListTile(
                        onTap: () => showContactDetailsSheet(context, c),
                        leading: CircleAvatar(child: Text(c.initials)),
                        title: Text(c.displayName),
                        subtitle: Text(
                          [
                            if (c.relationship.isNotEmpty) c.relationship,
                            c.email,
                            if (!c.canShare) 'Not on Tijori yet',
                            if (context
                                    .watch<AppState>()
                                    .contactDetails[c.id]
                                    ?.phone
                                case final phone? when phone.isNotEmpty)
                              phone,
                          ].join(' · '),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ConfirmChip(contact: c),
                            IconButton(
                              tooltip: 'Remove',
                              icon: const Icon(Icons.close),
                              onPressed: () => onRemove(c),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// "Confirmed in person · 28 Oct" / "Confirm (30 sec)" (ADR-007).
class _ConfirmChip extends StatelessWidget {
  const _ConfirmChip({required this.contact});

  final ContactItem contact;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final s = state.confirmStateOf(contact);
    if (s == ConfirmState.notOnTijori) return const SizedBox.shrink();
    void open() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ConfirmPersonScreen(contact: contact)));
    return switch (s) {
      ConfirmState.confirmed => Tooltip(
          message: confirmBadge(state, contact)!,
          child: TextButton.icon(
            onPressed: () => showConfirmedInfo(context, contact),
            icon: const Icon(Icons.verified_outlined, size: 18),
            label: const Text('Confirmed'),
          ),
        ),
      ConfirmState.paused => TextButton.icon(
          onPressed: open,
          icon: const Icon(Icons.gpp_maybe_outlined,
              size: 18, color: Color(0xFFC5221F)),
          label: const Text('Confirm again'),
        ),
      _ => TextButton(onPressed: open, child: const Text('Confirm (30 sec)')),
    };
  }
}

class _AddPersonSheet extends StatefulWidget {
  const _AddPersonSheet({required this.relation});

  final String relation;

  @override
  State<_AddPersonSheet> createState() => _AddPersonSheetState();
}

class _AddPersonSheetState extends State<_AddPersonSheet> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  late String _relation = widget.relation;
  String? _relationship;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final c = await context.read<AppState>().addContact(
            email: _email.text,
            name: _name.text,
            relation: _relation,
            relationship: _relationship ?? '',
          );
      if (!mounted) return;
      Navigator.pop(context);
      if (!c.canShare) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${c.displayName} isn\'t on Tijori yet. You can share with '
              'them once they sign up with ${c.email}.',
            ),
          ),
        );
      }
    } on ApiException catch (e) {
      setState(() {
        _saving = false;
        _error = e.statusCode == 429
            ? 'Too many additions. Please wait a while.'
            : e.message;
      });
    } catch (_) {
      setState(() {
        _saving = false;
        _error = 'Could not add. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final options =
        _relation == 'family' ? familyRelationships : trustedRelationships;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'family', label: Text('Family member')),
                  ButtonSegment(
                      value: 'trusted', label: Text('Trusted contact')),
                ],
                selected: {_relation},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() {
                  _relation = v.first;
                  _relationship = null;
                }),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Enter their name' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  helperText: 'The email they use (or will use) for Tijori',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                        .hasMatch((v ?? '').trim())
                    ? null
                    : 'Enter a valid email',
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                key: ValueKey(_relation),
                initialValue: _relationship,
                decoration: const InputDecoration(
                  labelText: 'Relationship (optional)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final r in options)
                    DropdownMenuItem(value: r, child: Text(r)),
                ],
                onChanged: (v) => setState(() => _relationship = v),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Adding…' : 'Add'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Private notes about a person: phone, notes, expected fee and days.
/// Encrypted on this device; only you can read them.
Future<void> showContactDetailsSheet(BuildContext context, ContactItem c) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _ContactDetailsSheet(contact: c),
    ),
  );
}

class _ContactDetailsSheet extends StatefulWidget {
  const _ContactDetailsSheet({required this.contact});

  final ContactItem contact;

  @override
  State<_ContactDetailsSheet> createState() => _ContactDetailsSheetState();
}

class _ContactDetailsSheetState extends State<_ContactDetailsSheet> {
  late final ContactDetails _old =
      context.read<AppState>().contactDetails[widget.contact.id] ??
          const ContactDetails();
  late final _phone = TextEditingController(text: _old.phone);
  late final _notes = TextEditingController(text: _old.notes);
  late final _fee = TextEditingController(text: _old.fee);
  late final _days = TextEditingController(text: _old.days);
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_phone, _notes, _fee, _days]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await context.read<AppState>().saveContactDetails(
            widget.contact.id,
            ContactDetails(
              phone: _phone.text,
              notes: _notes.text,
              fee: _fee.text,
              days: _days.text,
            ),
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e is ApiException ? e.message : 'Could not save. Try again.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.contact;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(c.displayName,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            Text(
              [if (c.relationship.isNotEmpty) c.relationship, c.email]
                  .join(' · '),
              style: const TextStyle(color: TijoriTheme.muted),
            ),
            const SizedBox(height: 6),
            const Text(
              'Private notes, encrypted on this device. Only you can read '
              'them — not the person, and not Tijori.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone'),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _fee,
                    decoration:
                        const InputDecoration(labelText: 'Expected fee (₹)'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _days,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Usual days'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notes,
              maxLines: 3,
              maxLength: 600,
              decoration: const InputDecoration(labelText: 'Notes'),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }
}
