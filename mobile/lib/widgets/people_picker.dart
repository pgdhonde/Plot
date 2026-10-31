import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/contact_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

// =============================================================================
// Choosing people for a record field (Nominee, Insured person, Executor…):
// tapping the field opens a dropdown of the family members (then trusted
// contacts) in People, narrowed as you type. Anyone else can be typed in and
// used as written. Names only are saved; several people are separated by
// ", ".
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

/// One line of the dropdown: a person from People, or the typed name.
class PersonOption {
  const PersonOption(this.name, {this.relationship = '', this.typed = false});

  final String name;
  final String relationship;

  /// "Use 'Meera Joshi'": a name that isn't in People.
  final bool typed;
}

/// What is being typed: the text after the last comma (empty right after a
/// comma or in an empty field).
String typingPart(String text) {
  final i = text.lastIndexOf(',');
  return (i < 0 ? text : text.substring(i + 1)).trim();
}

/// The dropdown's lines for [text], given everyone in People (family first).
/// While a name is being typed: the people it matches, then "Use '…'" unless
/// it's already exactly someone's name. Otherwise (empty, or right after a
/// comma or a complete name): everyone not yet in the field.
List<PersonOption> peopleOptions(String text, List<ContactItem> people) {
  final chosen = splitPeople(text).map((n) => n.toLowerCase()).toSet();
  final part = typingPart(text);
  final known = {for (final c in people) c.displayName.toLowerCase()};
  final completing = part.isNotEmpty &&
      !text.trimRight().endsWith(',') &&
      !known.contains(part.toLowerCase());
  final wanted = part.toLowerCase();
  return [
    for (final c in people)
      if (!chosen.contains(c.displayName.toLowerCase()) ||
          (completing && c.displayName.toLowerCase() == wanted))
        if (!completing || c.displayName.toLowerCase().contains(wanted))
          PersonOption(c.displayName, relationship: c.relationship),
    if (completing) PersonOption(part, typed: true),
  ];
}

/// The field's value after choosing [option] while [text] was typed: it
/// replaces the name being typed, or is added after the names already there.
String applyPersonOption(String text, PersonOption option) {
  final part = typingPart(text);
  final names = splitPeople(text);
  // The chosen person finishes what is being typed ("ro" → Rohan); after a
  // complete name, they are added next to it.
  final completing = part.isNotEmpty &&
      !text.trimRight().endsWith(',') &&
      option.name.toLowerCase().contains(part.toLowerCase());
  if (completing && names.isNotEmpty) names.removeLast();
  if (!names.contains(option.name)) names.add(option.name);
  return names.join(', ');
}

/// A record field with the people dropdown. [fieldBuilder] draws the text
/// field itself, using the given controller and focus node.
class PeopleDropdown extends StatefulWidget {
  const PeopleDropdown({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.fieldBuilder,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final Widget Function(BuildContext context) fieldBuilder;

  @override
  State<PeopleDropdown> createState() => _PeopleDropdownState();
}

class _PeopleDropdownState extends State<PeopleDropdown> {
  /// The text when the options were last worked out: choosing applies to it
  /// (the dropdown itself would overwrite the whole field).
  String _before = '';

  List<ContactItem> _people(BuildContext context) {
    final contacts = context.read<AppState>().contacts;
    return [
      for (final c in contacts)
        if (c.isFamily) c,
      for (final c in contacts)
        if (!c.isFamily) c,
    ];
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<PersonOption>(
      textEditingController: widget.controller,
      focusNode: widget.focusNode,
      displayStringForOption: (o) => applyPersonOption(_before, o),
      optionsBuilder: (value) {
        _before = value.text;
        return peopleOptions(value.text, _people(context));
      },
      onSelected: (o) {
        final text = applyPersonOption(_before, o);
        widget.controller.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        _before = text;
      },
      fieldViewBuilder: (context, controller, focusNode, onSubmit) =>
          widget.fieldBuilder(context),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(10),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              shrinkWrap: true,
              children: [
                for (final o in options)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      o.typed ? Icons.edit_outlined : Icons.person_outline,
                      size: 20,
                    ),
                    title: Text(o.typed ? "Use '${o.name}'" : o.name),
                    subtitle: o.typed
                        ? const Text('Someone not in your People list',
                            style: TextStyle(color: TijoriTheme.muted))
                        : o.relationship.isEmpty
                            ? null
                            : Text(o.relationship),
                    onTap: () => onSelected(o),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
