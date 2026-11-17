import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/date_fields.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'lookup_field.dart';
import 'people_picker.dart';
import 'record_form.dart';

// =============================================================================
// The one-page record form (ADR-014): a type's essential fields and document
// prompt, then "Add more details" (helpful) and "More details" (additional).
// Used by Add and Edit. Values are stored under each field's key; labels are
// only what people see.
// =============================================================================

/// What each level is called on screen.
const tierTitles = {
  FieldTier.essential: 'Key details',
  FieldTier.helpful: 'Helpful details',
  FieldTier.additional: 'Additional details',
};

const _tierIcons = {
  FieldTier.essential: Icons.badge_outlined,
  FieldTier.helpful: Icons.playlist_add_outlined,
  FieldTier.additional: Icons.more_horiz,
};

/// Is [field] a card's last four digits (exactly four digits allowed)?
bool isLastFourField(FieldSpec field) =>
    field.kind == 'masked' && field.key.toLowerCase().contains('last 4');

/// One field, drawn by its kind.
class TypedFieldInput extends StatefulWidget {
  const TypedFieldInput({
    super.key,
    required this.field,
    required this.controller,
    required this.onFill,
    this.note,
    this.enabled = true,
  });

  final FieldSpec field;
  final TextEditingController controller;
  final void Function(Map<String, String> values) onFill;
  final String? note;
  final bool enabled;

  @override
  State<TypedFieldInput> createState() => _TypedFieldInputState();
}

class _TypedFieldInputState extends State<TypedFieldInput> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Widget _text({
    TextInputType? keyboard,
    IconData? icon,
    int maxLines = 1,
    bool? date,
    String? note,
    Widget? suffix,
  }) {
    final f = widget.field;
    return LookupTextField(
      field: f.key,
      label: f.label,
      controller: widget.controller,
      focusNode: _focus,
      keyboardType: keyboard ?? fieldKeyboard(f.key),
      prefixIcon: icon ?? fieldIcon(f.key),
      minLines: 1,
      maxLines: maxLines,
      date: date,
      enabled: widget.enabled,
      note: widget.note ?? note,
      onFill: widget.onFill,
      suffixIcon: suffix,
    );
  }

  Widget _people() => PeopleDropdown(
        controller: widget.controller,
        focusNode: _focus,
        fieldBuilder: (_) => _text(
          icon: Icons.person_outline,
          note: 'Pick from your family, or type any name',
          suffix: const Icon(Icons.arrow_drop_down),
        ),
      );

  Widget _select() {
    final f = widget.field;
    final value = widget.controller.text.trim();
    final options = [
      ...f.options,
      // A value saved earlier that isn't a choice any more stays choosable.
      if (value.isNotEmpty && !f.options.contains(value)) value,
    ];
    return DropdownButtonFormField<String>(
      // ignore: deprecated_member_use
      value: value.isEmpty ? null : value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: f.label,
        prefixIcon: const Icon(Icons.list_alt_outlined),
        helperText: widget.note,
      ),
      items: [
        for (final o in options) DropdownMenuItem(value: o, child: Text(o)),
      ],
      onChanged: widget.enabled
          ? (v) => setState(() => widget.controller.text = v ?? '')
          : null,
    );
  }

  Widget _masked() {
    final f = widget.field;
    final lastFour = isLastFourField(f);
    return TextFormField(
      controller: widget.controller,
      enabled: widget.enabled,
      keyboardType: lastFour ? TextInputType.number : TextInputType.text,
      maxLength: lastFour ? 4 : null,
      inputFormatters:
          lastFour ? [FilteringTextInputFormatter.digitsOnly] : null,
      decoration: InputDecoration(
        labelText: f.label,
        prefixIcon: const Icon(Icons.pin_outlined),
        helperText: widget.note ??
            (lastFour
                ? 'Only the last 4 digits. Never the full number, CVV or PIN.'
                : 'Shown as •••• and the last 4 digits on the record page.'),
        helperMaxLines: 2,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.field;
    final Widget input = switch (f.kind) {
      'select' => _select(),
      'masked' => _masked(),
      'person' => _people(),
      'date' => _text(date: true, icon: Icons.event_outlined),
      'amount' => _text(
          keyboard: const TextInputType.numberWithOptions(decimal: true),
          icon: Icons.currency_rupee,
          date: false),
      'number' => _text(
          keyboard: TextInputType.number, icon: Icons.tag, date: false),
      'long' => _text(
          keyboard: TextInputType.multiline,
          icon: Icons.notes_outlined,
          maxLines: 4,
          date: false),
      _ => widget.enabled && isPeopleField(f.key) ? _people() : _text(),
    };
    return Padding(padding: const EdgeInsets.only(bottom: 14), child: input);
  }
}

/// A field that points to another record (Linked vehicle, Pledged asset…).
/// It stores no value: saving creates a record link.
class LinkFieldInput extends StatelessWidget {
  const LinkFieldInput({
    super.key,
    required this.field,
    required this.value,
    required this.onChanged,
    this.excludeRecordId,
    this.enabled = true,
  });

  final FieldSpec field;

  /// The linked record's id, or null.
  final String? value;
  final ValueChanged<String?> onChanged;

  /// The record being edited (it can't link to itself).
  final String? excludeRecordId;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final candidates = [
      for (final r in state.records)
        if (field.linkTo.contains(r.category) && r.id != excludeRecordId) r,
    ];
    String name(Record r) => r.title.isNotEmpty
        ? r.title
        : r.subtype.isNotEmpty
            ? r.subtype
            : state.categoryName(r.category);
    final where = field.linkTo.map(state.categoryName).join(', ');
    final hasValue = candidates.any((r) => r.id == value);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DropdownButtonFormField<String>(
        // ignore: deprecated_member_use
        value: hasValue ? value : null,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: field.label,
          prefixIcon: const Icon(Icons.link),
          helperText: candidates.isEmpty
              ? 'Add it under $where first, then link it here.'
              : 'Links the two records, so each shows the other.',
          helperMaxLines: 2,
        ),
        items: [
          const DropdownMenuItem<String>(value: null, child: Text('Not linked')),
          for (final r in candidates)
            DropdownMenuItem(
              value: r.id,
              child: Text(
                field.linkTo.length > 1
                    ? '${name(r)} · ${state.categoryName(r.category)}'
                    : name(r),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: enabled && candidates.isNotEmpty ? onChanged : null,
      ),
    );
  }
}

/// "Suggested document: FD receipt" with an Attach button.
class DocumentPrompt extends StatelessWidget {
  const DocumentPrompt({
    super.key,
    required this.prompt,
    required this.onAttach,
    this.enabled = true,
  });

  final String prompt;
  final VoidCallback onAttach;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F1EA),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.description_outlined,
              size: 20, color: ClassicTheme.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                const TextSpan(
                  text: 'Suggested document\n',
                  style: TextStyle(fontSize: 11.5, color: ClassicTheme.muted),
                ),
                TextSpan(
                  text: prompt,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ]),
            ),
          ),
          TextButton.icon(
            onPressed: enabled ? onAttach : null,
            icon: const Icon(Icons.attach_file, size: 18),
            label: const Text('Attach'),
          ),
        ],
      ),
    );
  }
}

/// The type's fields, level by level, plus "Other details": values saved
/// earlier that this type's form doesn't ask for (kept, and editable).
class TypedRecordForm extends StatelessWidget {
  const TypedRecordForm({
    super.key,
    required this.type,
    required this.controllers,
    required this.links,
    required this.onLinkChanged,
    required this.revealed,
    required this.onReveal,
    required this.onAttach,
    required this.onFill,
    this.otherFields = const [],
    this.notes = const {},
    this.recordId,
    this.enabled = true,
  });

  final TypeSpec type;

  /// Controllers by field key; every value field of [type] has one.
  final Map<String, TextEditingController> controllers;

  /// Linked record ids by link field key.
  final Map<String, String?> links;
  final void Function(String key, String? recordId) onLinkChanged;

  /// How many levels after the essential one are open (0, 1 or 2).
  final int revealed;
  final ValueChanged<int> onReveal;

  /// Attach a file for a document prompt.
  final void Function(String prompt) onAttach;
  final void Function(String key, Map<String, String> values) onFill;

  /// Keys of saved values outside this type's form.
  final List<String> otherFields;
  final Map<String, String> notes;
  final String? recordId;
  final bool enabled;

  /// The levels after the essential one that have anything to show.
  List<FieldTier> get _laterTiers => [
        for (final t in [FieldTier.helpful, FieldTier.additional])
          if (type.fieldsIn(t).isNotEmpty || type.documentFor(t).isNotEmpty) t,
      ];

  Widget _field(FieldSpec f) => f.isLink
      ? LinkFieldInput(
          field: f,
          value: links[f.key],
          onChanged: (id) => onLinkChanged(f.key, id),
          excludeRecordId: recordId,
          enabled: enabled,
        )
      : TypedFieldInput(
          field: f,
          controller: controllers[f.key]!,
          note: notes[f.key],
          enabled: enabled,
          onFill: (values) => onFill(f.key, values),
        );

  Widget _tier(FieldTier tier) {
    final prompt = type.documentFor(tier);
    return FormSectionCard(
      title: tierTitles[tier]!,
      icon: _tierIcons[tier]!,
      children: [
        for (final f in type.fieldsIn(tier)) _field(f),
        if (prompt.isNotEmpty)
          DocumentPrompt(
            prompt: prompt,
            enabled: enabled,
            onAttach: () => onAttach(prompt),
          ),
        if (type.fieldsIn(tier).isEmpty && prompt.isEmpty)
          const Text('Nothing to add here.',
              style: TextStyle(color: ClassicTheme.muted)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final later = _laterTiers;
    final open = later.take(revealed).toList();
    final next = revealed < later.length ? later[revealed] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tier(FieldTier.essential),
        for (final t in open) _tier(t),
        if (next != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: OutlinedButton.icon(
              key: ValueKey('reveal-${next.name}'),
              onPressed: enabled ? () => onReveal(revealed + 1) : null,
              icon: const Icon(Icons.add),
              label: Text(next == FieldTier.helpful && revealed == 0
                  ? 'Add more details'
                  : 'More details'),
            ),
          ),
        if (otherFields.isNotEmpty)
          FormSectionCard(
            title: 'Other details',
            icon: Icons.inventory_2_outlined,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'Saved earlier. This kind of record doesn’t ask for them '
                  'any more, but they are kept. Clear a box to remove it.',
                  style: TextStyle(color: ClassicTheme.muted, fontSize: 12.5),
                ),
              ),
              for (final k in otherFields)
                TypedFieldInput(
                  field: FieldSpec(key: k, label: k),
                  controller: controllers[k]!,
                  enabled: enabled,
                  onFill: (values) => onFill(k, values),
                ),
            ],
          ),
      ],
    );
  }
}

/// Saved values in the type's levels, with labels, then the rest under
/// "Other details". Read-only.
class TypedDetailsView extends StatelessWidget {
  const TypedDetailsView({super.key, required this.type, required this.values});

  final TypeSpec type;
  final Map<String, String> values;

  @override
  Widget build(BuildContext context) {
    final shown = <String>{};
    final cards = <Widget>[];
    for (final tier in FieldTier.values) {
      final rows = <Widget>[
        for (final f in type.fieldsIn(tier))
          if (!f.isLink && (values[f.key] ?? '').trim().isNotEmpty)
            DetailRow(
              field: f.key,
              label: f.label,
              value: values[f.key]!,
              masked: f.kind == 'masked',
            ),
      ];
      for (final f in type.fieldsIn(tier)) {
        shown.add(f.key);
      }
      if (rows.isNotEmpty) {
        cards.add(FormSectionCard(
          title: tierTitles[tier]!,
          icon: _tierIcons[tier]!,
          children: rows,
        ));
      }
    }
    final rest = {
      for (final e in values.entries)
        if (!shown.contains(e.key) && e.value.trim().isNotEmpty) e.key: e.value,
    };
    if (rest.isNotEmpty) {
      cards.add(FormSectionCard(
        title: 'Other details',
        icon: Icons.inventory_2_outlined,
        children: [
          for (final e in rest.entries) DetailRow(field: e.key, value: e.value),
        ],
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: cards,
    );
  }
}

/// How many later levels to open for [values]: up to the last one holding
/// something, so nothing saved is hidden.
int revealedFor(TypeSpec type, Map<String, String> values,
    {Map<String, String?> links = const {}}) {
  bool has(FieldTier t) => type.fieldsIn(t).any((f) => f.isLink
      ? links[f.key] != null
      : (values[f.key] ?? '').trim().isNotEmpty);
  final later = [
    for (final t in [FieldTier.helpful, FieldTier.additional])
      if (type.fieldsIn(t).isNotEmpty || type.documentFor(t).isNotEmpty) t,
  ];
  var open = 0;
  for (var i = 0; i < later.length; i++) {
    if (has(later[i])) open = i + 1;
  }
  return open;
}

/// Date values the reminder offer understands, from typed date fields whose
/// names don't say "date" ("Renewal reminder", "Last counted").
Map<String, String> reminderValues(TypeSpec type, Map<String, String> values) => {
      for (final e in values.entries)
        if (type.field(e.key)?.kind == 'date' && !isDateField(e.key))
          '${e.key} date': e.value
        else
          e.key: e.value,
    };
