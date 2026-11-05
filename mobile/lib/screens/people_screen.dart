import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/contact_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/share_widgets.dart' show avatarColorFor;
import 'person_screen.dart';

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

  Future<void> _add(String relation) =>
      showAddPersonSheet(context, relation: relation);

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final contacts = state.contacts;
    final family = contacts.where((c) => c.isFamily).toList();
    final trusted = contacts.where((c) => !c.isFamily).toList();
    // Only the family's owner manages its people (ADR-011).
    final owner = state.activeFamily?.isOwner ?? true;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.onboarding ? 'Add your people' : 'People',
            style: const TextStyle(fontWeight: FontWeight.w800)),
        automaticallyImplyLeading: !widget.onboarding,
        leading: widget.onboarding || !Navigator.of(context).canPop()
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Center(
                  child: IconButton(
                    tooltip: 'Back',
                    style: IconButton.styleFrom(
                      backgroundColor:
                          TijoriTheme.accent.withValues(alpha: 0.1),
                      foregroundColor: TijoriTheme.accent,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back, size: 20),
                  ),
                ),
              ),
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
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          const Text('YOUR CIRCLE',
              style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w800,
                  color: TijoriTheme.accent)),
          const SizedBox(height: 8),
          const Text('People who matter,\nall in one place.',
              style: TextStyle(
                  fontSize: 27,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.9,
                  color: TijoriTheme.ink)),
          const SizedBox(height: 10),
          Text(
            widget.onboarding
                ? 'Who might need your family information one day? Add them '
                    'now so you can share records with them in one tap.'
                : owner
                    ? 'Add family and trusted contacts to your Tijori circle. '
                        'You stay in control of what each person can access.'
                    : "The members of ${state.activeFamily?.name ?? 'this family'}. "
                        'You can share your records here with them. The '
                        "family's owner manages this list.",
            style: const TextStyle(
                color: TijoriTheme.muted, fontSize: 13.5, height: 1.45),
          ),
          const SizedBox(height: 24),
          _Section(
            title: 'Family members',
            color: const Color(0xFF3B5BDB),
            empty: 'Spouse, parents, children…',
            people: family,
            onAdd: owner ? () => _add('family') : null,
          ),
          if (owner) ...[
            const SizedBox(height: 24),
            _Section(
              title: 'Trusted contacts',
              color: const Color(0xFF0C8F84),
              empty: 'Lawyer, CA, financial adviser, a close friend…',
              people: trusted,
              onAdd: () => _add('trusted'),
            ),
          ],
          const SizedBox(height: 24),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.verified_user_outlined,
                  size: 18, color: TijoriTheme.muted),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Your records stay private. Adding someone shares nothing '
                  'by itself — you choose what to share, record by record, '
                  'and can change it at any time.',
                  style: TextStyle(
                      color: TijoriTheme.muted, fontSize: 12.5, height: 1.45),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.color,
    required this.empty,
    required this.people,
    required this.onAdd,
  });

  final String title;

  /// The section's accent: the bar beside the title and the Add button.
  final Color color;
  final String empty;
  final List<ContactItem> people;

  /// Null when this person can't add people here (not the owner).
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 4,
              height: 22,
              decoration: BoxDecoration(
                  color: color, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: TijoriTheme.ink)),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(people.length.toString().padLeft(2, '0'),
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: color)),
                  ),
                ],
              ),
            ),
            if (onAdd != null)
              TextButton.icon(
                onPressed: onAdd,
                style: TextButton.styleFrom(
                  foregroundColor: color,
                  backgroundColor: color.withValues(alpha: 0.08),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
                label: const Text('Add',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: TijoriTheme.line),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x0F1F2A44),
                  blurRadius: 18,
                  offset: Offset(0, 6)),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: people.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    empty,
                    style: const TextStyle(color: TijoriTheme.muted),
                  ),
                )
              : Column(
                  children: [
                    for (final (i, c) in people.indexed) ...[
                      if (i > 0)
                        const Divider(
                            height: 1, indent: 88, color: TijoriTheme.line),
                      _PersonRow(contact: c),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

/// One person: a soft initials tile, name, relationship and email, and
/// where things stand. Tapping opens their page (confirm, notes, what's
/// shared with them, remove).
class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.contact});

  final ContactItem contact;

  @override
  Widget build(BuildContext context) {
    final c = contact;
    final tone = avatarColorFor(c.email);
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PersonScreen(contactId: c.id)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 10, 16),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(c.initials,
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color.lerp(tone, Colors.black, 0.2))),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: TijoriTheme.ink)),
                  const SizedBox(height: 3),
                  Text(
                    [if (c.relationship.isNotEmpty) c.relationship, c.email]
                        .join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5, color: TijoriTheme.muted),
                  ),
                  const SizedBox(height: 6),
                  PersonStatus(contact: c),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: TijoriTheme.muted),
          ],
        ),
      ),
    );
  }
}

/// Adds a family member or trusted contact; returns them, or null if
/// cancelled. Used from People and from a record's share sheet.
Future<ContactItem?> showAddPersonSheet(BuildContext context,
    {String relation = 'family'}) {
  return showModalBottomSheet<ContactItem>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _AddPersonSheet(relation: relation),
    ),
  );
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
      Navigator.pop(context, c);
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
        content:
            Text(e is ApiException ? e.message : 'Could not save. Try again.'),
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
                    decoration: const InputDecoration(labelText: 'Usual days'),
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
