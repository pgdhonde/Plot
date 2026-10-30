import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/contact_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

// =============================================================================
// Choosing people for a record field (Nominee, Insured person, Executor…)
// from the family members and trusted contacts in People. The field stays
// free text: anyone can still be typed in, family or not. Names only are
// written; several people are separated by ", ".
// =============================================================================

/// Fields that name a person who can be chosen from People. Notes and
/// actions that only mention one ("Beneficiary context", "Update nominee")
/// are not included.
bool isPeopleField(String field) {
  final f = field.trim().toLowerCase();
  return f == 'nominee' ||
      f == 'nominees' ||
      f == 'beneficiary' ||
      f == 'beneficiaries' ||
      f == 'insured person' ||
      f.startsWith('executor') ||
      f.endsWith('guardian');
}

/// The names in a field's value: "Asha, Rohan" → [Asha, Rohan].
List<String> splitPeople(String value) => [
      for (final n in value.split(','))
        if (n.trim().isNotEmpty) n.trim(),
    ];

/// The field's new value after choosing [chosen] from [known] (every name
/// the picker offered). Names typed by hand stay where they were; known names
/// that were unticked go; newly ticked ones are added at the end.
String mergePeople(String current, Set<String> chosen, Set<String> known) {
  final kept = [
    for (final n in splitPeople(current))
      if (!known.contains(n) || chosen.contains(n)) n,
  ];
  final added = [
    for (final n in chosen)
      if (!kept.contains(n)) n,
  ];
  return [...kept, ...added].join(', ');
}

/// What the picker returns: the new value, or "type someone else".
sealed class PeoplePickResult {
  const PeoplePickResult();
}

class PeoplePicked extends PeoplePickResult {
  const PeoplePicked(this.value);
  final String value;
}

class TypeSomeoneElse extends PeoplePickResult {
  const TypeSomeoneElse();
}

/// Opens the list of family members and trusted contacts for [field].
Future<PeoplePickResult?> showPeoplePicker(
  BuildContext context, {
  required String field,
  required String current,
}) async {
  final state = context.read<AppState>();
  if (state.contacts.isEmpty) await state.loadContacts();
  if (!context.mounted) return null;
  return showModalBottomSheet<PeoplePickResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _PeopleSheet(
      field: field,
      current: current,
      contacts: state.contacts,
    ),
  );
}

class _PeopleSheet extends StatefulWidget {
  const _PeopleSheet({
    required this.field,
    required this.current,
    required this.contacts,
  });

  final String field;
  final String current;
  final List<ContactItem> contacts;

  @override
  State<_PeopleSheet> createState() => _PeopleSheetState();
}

class _PeopleSheetState extends State<_PeopleSheet> {
  late final List<ContactItem> _family;
  late final List<ContactItem> _trusted;
  late final Set<String> _known;
  late final Set<String> _chosen;

  @override
  void initState() {
    super.initState();
    _family = [for (final c in widget.contacts) if (c.isFamily) c];
    _trusted = [for (final c in widget.contacts) if (!c.isFamily) c];
    _known = {for (final c in widget.contacts) c.displayName};
    final current = splitPeople(widget.current).toSet();
    _chosen = {for (final n in _known) if (current.contains(n)) n};
  }

  Widget _person(ContactItem c) => CheckboxListTile(
        value: _chosen.contains(c.displayName),
        onChanged: (on) => setState(() => on == true
            ? _chosen.add(c.displayName)
            : _chosen.remove(c.displayName)),
        secondary: CircleAvatar(child: Text(c.initials)),
        title: Text(c.displayName),
        subtitle: c.relationship.isEmpty ? null : Text(c.relationship),
        controlAffinity: ListTileControlAffinity.trailing,
      );

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(text,
            style: const TextStyle(
                fontWeight: FontWeight.w700, color: ClassicTheme.muted)),
      );

  @override
  Widget build(BuildContext context) {
    final nobody = widget.contacts.isEmpty;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(widget.field,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            if (nobody)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Add family members in People to pick them here. You can '
                  'still type any name.',
                  style: TextStyle(color: ClassicTheme.muted),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (_family.isNotEmpty) ...[
                      _heading('Family members'),
                      for (final c in _family) _person(c),
                    ],
                    if (_trusted.isNotEmpty) ...[
                      _heading('Trusted contacts'),
                      for (final c in _trusted) _person(c),
                    ],
                  ],
                ),
              ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Someone else…'),
              subtitle: const Text('Type a name, even if not in your family'),
              onTap: () =>
                  Navigator.of(context).pop(const TypeSomeoneElse()),
            ),
            if (!nobody)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(PeoplePicked(
                      mergePeople(widget.current, _chosen, _known))),
                  child: const Text('Done'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
