import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/date_fields.dart';
import '../core/screen_security.dart';
import '../screens/lock_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'lookup_field.dart';
import 'people_picker.dart';

// =============================================================================
// Field grouping and per-field hints, shared by every category's form and by
// the read-only details view, so a field always appears in the same place.
// =============================================================================

/// A titled group of fields ("Amounts", "Dates & renewals"…).
class FieldGroup {
  const FieldGroup(this.title, this.icon, this.fields);

  final String title;
  final IconData icon;
  final List<String> fields;
}

enum _Kind { key, money, dates, people, place, notes }

const _groupTitles = {
  _Kind.key: ('Key details', Icons.badge_outlined),
  _Kind.money: ('Amounts', Icons.currency_rupee),
  _Kind.dates: ('Dates & renewals', Icons.event_outlined),
  _Kind.people: ('People & contacts', Icons.people_outline),
  _Kind.place: ('Where to find it', Icons.place_outlined),
  _Kind.notes: ('Notes', Icons.sticky_note_2_outlined),
};

bool _has(String f, List<String> words) => words.any(f.contains);

_Kind _kindOf(String field) {
  final f = field.toLowerCase();
  // Size, not a place ("Area covered" by an agent is a place).
  if (f.contains('area and unit')) return _Kind.key;
  if (_has(f, ['pin code', 'pincode']) || f == 'state') return _Kind.place;
  if (_has(f, ['ifsc', 'reference', 'number', 'policy no', 'account no'])) {
    // Identifiers, even when they mention a person ("Consumer number").
    if (!_has(f, ['phone', 'mobile'])) return _Kind.key;
  }
  // Before amounts: "EMI deduction date" and "Fee due date" are dates.
  if (isDateField(field)) return _Kind.dates;
  if (_has(f, [
    'amount', 'premium', 'instalment', 'sum insured', 'value', 'price',
    'fee', 'outstanding', 'balance', 'cost', 'salary', 'income', 'emi',
  ])) {
    return _Kind.money;
  }
  if (_has(f, ['year', 'period', 'frequency', 'tenure', 'term'])) {
    return _Kind.dates;
  }
  if (_has(f, [
    'email', 'phone', 'mobile', 'contact', 'nominee', 'person', 'agent',
    'adviser', 'advisor', 'lawyer', 'doctor', 'custodian', 'responsible',
    'recipient', 'professional', 'relationship', 'beneficiar', 'holder',
    'executor', 'guardian', 'office name', 'belongs', 'guarantor',
    'manager', 'parties', 'people involved', 'hr name',
  ])) {
    return _Kind.people;
  }
  if (_has(f, [
    'location', 'address', 'stored', 'where', 'locker', 'branch', 'area',
    'kept', 'original',
  ])) {
    return _Kind.place;
  }
  if (_has(f, [
    'note', 'instruction', 'summary', 'when to', 'when it', 'description',
    'remark', 'details', 'context', 'responsibilit', 'matter', 'role',
    'guidance', 'issues', 'ingredients', 'help they', 'impact', 'disclosure',
  ])) {
    return _Kind.notes;
  }
  return _Kind.key;
}

/// Splits [fields] into display groups, keeping each field's original order.
/// Short forms stay as one "Details" group.
List<FieldGroup> groupFields(List<String> fields) {
  final buckets = <_Kind, List<String>>{};
  for (final f in fields) {
    buckets.putIfAbsent(_kindOf(f), () => []).add(f);
  }
  if (fields.length <= 3 || buckets.length == 1) {
    return [FieldGroup('Details', Icons.badge_outlined, fields)];
  }
  return [
    for (final kind in _Kind.values)
      if (buckets[kind] case final list?)
        FieldGroup(_groupTitles[kind]!.$1, _groupTitles[kind]!.$2, list),
  ];
}

/// Icon shown inside a field.
IconData fieldIcon(String field) {
  final f = field.toLowerCase();
  if (f == 'category') return Icons.folder_open_outlined;
  if (f == 'type') return Icons.category_outlined;
  if (isDateField(field)) return Icons.event_outlined;
  if (f.contains('email')) return Icons.alternate_email;
  if (_has(f, ['phone', 'mobile'])) return Icons.phone_outlined;
  if (f.contains('ifsc')) return Icons.account_balance_outlined;
  return switch (_kindOf(field)) {
    _Kind.money => Icons.currency_rupee,
    _Kind.dates => Icons.schedule_outlined,
    _Kind.people => Icons.person_outline,
    _Kind.place => Icons.place_outlined,
    _Kind.notes => Icons.notes_outlined,
    _Kind.key => _has(f, ['reference', 'number', 'no.', 'id'])
        ? Icons.tag
        : Icons.short_text,
  };
}

TextInputType fieldKeyboard(String field) {
  final f = field.toLowerCase();
  if (f.contains('email')) return TextInputType.emailAddress;
  if (_has(f, ['phone', 'mobile'])) return TextInputType.phone;
  if (_kindOf(field) == _Kind.money) {
    return const TextInputType.numberWithOptions(decimal: true);
  }
  if (_isLong(field)) return TextInputType.multiline;
  return TextInputType.text;
}

bool _isLong(String field) {
  final kind = _kindOf(field);
  final f = field.toLowerCase();
  return kind == _Kind.notes || f.contains('address');
}

// =============================================================================
// Form pieces
// =============================================================================

/// Coloured banner at the top of a record form.
class RecordFormHeader extends StatelessWidget {
  const RecordFormHeader({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [ClassicTheme.brand, ClassicTheme.accent],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: Colors.white, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      color: Color(0xFFD7E4FA),
                      fontSize: 13,
                      height: 1.3,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 13, color: Colors.white),
                      SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Details are encrypted on this device',
                          style:
                              TextStyle(color: Colors.white, fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A white card with a small icon + title heading.
class FormSectionCard extends StatelessWidget {
  const FormSectionCard({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.trailing,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF4FD),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 17, color: ClassicTheme.accent),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: ClassicTheme.ink,
                    ),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// One record field: icon, right keyboard, date picker or lookup as needed.
/// Fields that name a person (Nominee, Executor…) can also be chosen from
/// the family members and trusted contacts in People.
class RecordFieldInput extends StatefulWidget {
  const RecordFieldInput({
    super.key,
    required this.field,
    required this.controller,
    required this.onFill,
    this.note,
    this.enabled = true,
  });

  final String field;
  final TextEditingController controller;
  final void Function(Map<String, String> values) onFill;
  final String? note;
  final bool enabled;

  @override
  State<RecordFieldInput> createState() => _RecordFieldInputState();
}

class _RecordFieldInputState extends State<RecordFieldInput> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final long = _isLong(field);
    final people = widget.enabled && isPeopleField(field);
    Widget input(BuildContext context) => LookupTextField(
          field: field,
          controller: widget.controller,
          focusNode: _focus,
          keyboardType: fieldKeyboard(field),
          // The ₹ icon already marks amounts.
          prefixIcon: fieldIcon(field),
          minLines: 1,
          maxLines: long ? 4 : 1,
          enabled: widget.enabled,
          note: widget.note ??
              (people ? 'Pick from your family, or type any name' : null),
          onFill: widget.onFill,
          suffixIcon: people ? const Icon(Icons.arrow_drop_down) : null,
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: people
          ? PeopleDropdown(
              controller: widget.controller,
              focusNode: _focus,
              fieldBuilder: input,
            )
          : input(context),
    );
  }
}

/// All of a record's fields, grouped into section cards, with a progress
/// line on top. [extraFields] go in a collapsed "More details" card.
class RecordFieldSections extends StatelessWidget {
  const RecordFieldSections({
    super.key,
    required this.fields,
    required this.controllers,
    required this.onFill,
    this.extraFields = const [],
    this.notes = const {},
    this.enabled = true,
  });

  final List<String> fields;
  final List<String> extraFields;
  final Map<String, TextEditingController> controllers;

  /// Called with values a lookup found; the String is the looked-up field.
  final void Function(String field, Map<String, String> values) onFill;

  /// Helper text for particular fields (e.g. "From your bill — please check").
  final Map<String, String> notes;
  final bool enabled;

  Widget _input(String f) => RecordFieldInput(
        field: f,
        controller: controllers[f]!,
        note: notes[f],
        enabled: enabled,
        onFill: (values) => onFill(f, values),
      );

  @override
  Widget build(BuildContext context) {
    final all = [...fields, ...extraFields];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([for (final f in all) controllers[f]]),
          builder: (context, _) {
            final filled =
                all.where((f) => controllers[f]!.text.trim().isNotEmpty).length;
            return _Progress(filled: filled, total: all.length);
          },
        ),
        const SizedBox(height: 14),
        for (final group in groupFields(fields))
          FormSectionCard(
            title: group.title,
            icon: group.icon,
            children: [for (final f in group.fields) _input(f)],
          ),
        if (extraFields.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            clipBehavior: Clip.antiAlias,
            child: Theme(
              data: Theme.of(context)
                  .copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                leading: const Icon(Icons.add_circle_outline,
                    color: ClassicTheme.accent),
                title: Text(
                  'Add more details (${extraFields.length})',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text('Other things you can note down'),
                childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                children: [for (final f in extraFields) _input(f)],
              ),
            ),
          ),
      ],
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.filled, required this.total});

  final int filled;
  final int total;

  @override
  Widget build(BuildContext context) {
    final value = total == 0 ? 0.0 : filled / total;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 7,
              backgroundColor: ClassicTheme.line,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          '$filled of $total filled',
          style: const TextStyle(
            color: ClassicTheme.muted,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// Bottom bar with the form's main button; stays visible while scrolling.
class FormSaveBar extends StatelessWidget {
  const FormSaveBar({
    super.key,
    required this.label,
    required this.onPressed,
    this.saving = false,
    this.icon = Icons.lock_outline,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool saving;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: FilledButton.icon(
            onPressed: saving ? null : onPressed,
            icon: saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(icon),
            label: Text(saving ? 'Saving…' : label),
          ),
        ),
      ),
    );
  }
}

/// Name + type inputs at the top of a record form.
class RecordBasicsCard extends StatelessWidget {
  const RecordBasicsCard({
    super.key,
    required this.nameController,
    required this.types,
    required this.type,
    required this.onTypeChanged,
    this.enabled = true,
    this.nameHint,
    this.typeError = false,
  });

  /// Shows "Choose what kind it is" (nothing chosen yet on save).
  final bool typeError;

  /// Used as the name when left empty (shown as the hint).
  final String? nameHint;
  final TextEditingController nameController;
  final List<String> types;

  /// The chosen kind; null until the user picks one.
  final String? type;
  final ValueChanged<String> onTypeChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return FormSectionCard(
      title: 'About this record',
      icon: Icons.folder_open_outlined,
      children: [
        TextField(
          controller: nameController,
          enabled: enabled,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: nameHint == null ? 'Name' : 'Name (optional)',
            hintText: nameHint ?? 'e.g. Pune flat, Dad’s health cover',
            prefixIcon: const Icon(Icons.label_outline),
            helperText: 'The name isn’t encrypted — keep account numbers, '
                'bank or insurer names and other private details in the '
                'fields below.',
            helperMaxLines: 3,
          ),
        ),
        const SizedBox(height: 14),
        if (types.length > 1) ...[
          Text(
            'What kind is it?',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: typeError ? Theme.of(context).colorScheme.error : null,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in types)
                ChoiceChip(
                  label: Text(t),
                  selected: t == type,
                  onSelected: enabled ? (_) => onTypeChanged(t) : null,
                ),
            ],
          ),
          if (typeError)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Choose what kind it is',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ),
          const SizedBox(height: 14),
        ],
      ],
    );
  }
}

// =============================================================================
// Read-only details
// =============================================================================

/// Decrypted values shown in the same groups as the form.
class RecordDetailsView extends StatelessWidget {
  const RecordDetailsView({super.key, required this.values});

  final Map<String, String> values;

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (final group in groupFields(values.keys.toList()))
        FormSectionCard(
          title: group.title,
          icon: group.icon,
          children: [
            for (final f in group.fields)
              DetailRow(field: f, value: values[f]!),
          ],
        ),
    ];
    // Two columns on desktop: groups alternate left and right.
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth < 860
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: cards,
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final side in [0, 1]) ...[
                  if (side == 1) const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = side; i < cards.length; i += 2) cards[i],
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

/// Identifiers worth hiding when the screen might be seen by others
/// (account, policy, PAN, Aadhaar numbers…). Phone numbers and IFSC codes
/// aren't secret, so they stay visible.
bool isSensitiveField(String field) {
  final f = field.toLowerCase();
  if (_has(f, [
    'phone', 'mobile', 'ifsc', 'registration reference', 'pin code', 'pincode',
  ])) {
    return false;
  }
  // Short words only as whole words: "pan" must not catch "Company".
  if (RegExp(r'\b(pan|pin|uan|upi)\b').hasMatch(f)) return true;
  return _has(f, [
    'account', 'policy', 'aadhaar', 'aadhar', 'passport', 'licence',
    'license', 'folio', 'pf number', 'document number', 'consumer',
    'loan reference', 'acknowledgement', 'employee id', 'password',
  ]);
}

/// "•••• 4321": enough to recognise the value without exposing it.
String maskValue(String value) {
  final v = value.trim();
  if (v.length <= 4) return '••••';
  return '•••• ${v.substring(v.length - 4)}';
}

class DetailRow extends StatefulWidget {
  const DetailRow({
    super.key,
    required this.field,
    required this.value,
    this.label,
    this.masked = false,
  });

  /// The stored field name (decides the icon and whether it is hidden).
  final String field;
  final String value;

  /// What it is called on screen, when that differs from [field].
  final String? label;

  /// Hidden behind "Show" even if the name doesn't suggest it (ADR-014
  /// masked fields).
  final bool masked;

  @override
  State<DetailRow> createState() => _DetailRowState();
}

class _DetailRowState extends State<DetailRow> {
  late final bool _sensitive = widget.masked || isSensitiveField(widget.field);
  bool _revealed = false;

  /// Showing a hidden number may need the password first (ADR-009); once
  /// confirmed, others show without asking until Tijori locks.
  Future<void> _toggle(bool hidden) async {
    final state = context.read<AppState?>();
    if (hidden &&
        state != null &&
        state.passwordChecks.askBeforeReveal &&
        !state.revealAllowed) {
      final ok = await confirmWithPassword(context,
          reason: 'Showing hidden numbers needs your password.');
      if (!ok || !mounted) return;
      state.revealAllowed = true;
    }
    setState(() => _revealed = !_revealed);
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final value = widget.value;
    final hidden = _sensitive && !_revealed;
    final shown = hidden
        ? maskValue(value)
        : _kindOf(field) == _Kind.money && !value.startsWith('₹')
            ? '₹ $value'
            : value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(fieldIcon(field), size: 19, color: ClassicTheme.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.label ?? field,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: ClassicTheme.muted,
                  ),
                ),
                const SizedBox(height: 2),
                hidden
                    ? Text(
                        shown,
                        style: const TextStyle(
                          fontSize: 15,
                          color: ClassicTheme.ink,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 1,
                        ),
                      )
                    // A revealed hidden number stays out of screenshots.
                    : SecureContent(
                        enabled: _sensitive,
                        child: SelectableText(
                          shown,
                          style: const TextStyle(
                            fontSize: 15,
                            color: ClassicTheme.ink,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
              ],
            ),
          ),
          if (_sensitive)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: hidden ? 'Show' : 'Hide',
              icon: Icon(
                hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                size: 20,
                color: ClassicTheme.muted,
              ),
              onPressed: () => _toggle(hidden),
            ),
        ],
      ),
    );
  }
}

// =============================================================================
// Whose is it?
// =============================================================================

/// The detail that says whose a record is (stored encrypted like the rest).
const belongsToField = 'Belongs to';

const whoseOptions = [
  'Me',
  'Spouse',
  'Child',
  'Parents',
  'In-laws',
  'Grandparents',
  'Someone else',
];

/// Lets people add their family members' things, not just their own.
class WhoseCard extends StatelessWidget {
  const WhoseCard({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.myName = '',
    this.family = const {},
  });

  final String value;
  final ValueChanged<String> onChanged;
  final bool enabled;

  /// The signed-in user's name, shown on the "Me" choice ("Me (Pournima)").
  /// Only the label changes; the stored value stays "Me".
  final String myName;

  /// Family members by name → their relationship ('' if none). Choosing one
  /// saves their name, so Kya Hai can show what belongs to whom.
  final Map<String, String> family;

  List<String> get _options => [
        whoseOptions.first,
        ...family.keys,
        ...whoseOptions.skip(1),
      ];

  String _label(String option) {
    final first = myName.trim().split(RegExp(r'\s+')).first;
    if (option == whoseOptions.first) {
      return first.isNotEmpty ? '$option ($first)' : option;
    }
    final relation = family[option] ?? '';
    return relation.isEmpty ? option : '$option ($relation)';
  }

  @override
  Widget build(BuildContext context) {
    return FormSectionCard(
      title: 'Whose is it?',
      icon: Icons.people_outline,
      children: [
        const Text(
          "You can keep your parents', spouse's or children's things here "
          'too.',
          style: TextStyle(color: ClassicTheme.muted, fontSize: 12.5),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final option in _options)
              ChoiceChip(
                label: Text(_label(option)),
                selected: _options.contains(value)
                    ? value == option
                    : option == whoseOptions.last,
                onSelected: enabled ? (_) => onChanged(option) : null,
              ),
          ],
        ),
        const SizedBox(height: 14),
      ],
    );
  }
}
