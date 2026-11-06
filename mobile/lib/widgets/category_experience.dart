import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/date_fields.dart';
import '../core/money.dart';
import '../core/nomination.dart';
import '../core/readiness.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'tijori_ui.dart';

// =============================================================================
// Category pages that feel alive: what needs attention, "what if" tools,
// checklists and a warmer tone, for Property, Pets and Investments.
//
// Everything the user saves here is an ordinary record detail ("Expected
// monthly rent", "Papers verified", "Memories"…), so it is encrypted on the
// device and shared exactly like the other details.
// =============================================================================

/// Saves changed details of the record (encrypted on this device).
typedef SaveDetails = Future<void> Function(Map<String, String> changed);

/// Where a "Fix" button can take the user on the record page.
enum RecordSpot { edit, documents, people, todo }

class CategoryExperience extends StatelessWidget {
  const CategoryExperience({
    super.key,
    required this.record,
    required this.values,
    required this.readiness,
    required this.onSave,
    required this.onGo,
  });

  static const supported = {'property', 'pets', 'investments'};

  static bool supports(String categoryId) => supported.contains(categoryId);

  final Record record;
  final Map<String, String> values;
  final RecordReadiness readiness;
  final SaveDetails onSave;
  final ValueChanged<RecordSpot> onGo;

  @override
  Widget build(BuildContext context) => switch (record.category) {
        'property' => PropertyExperience(
            record: record,
            values: values,
            readiness: readiness,
            onSave: onSave,
            onGo: onGo,
          ),
        'pets' => PetExperience(
            record: record,
            values: values,
            readiness: readiness,
            onSave: onSave,
            onGo: onGo,
          ),
        'investments' => InvestmentExperience(
            record: record,
            values: values,
            readiness: readiness,
            onSave: onSave,
            onGo: onGo,
          ),
        _ => const SizedBox.shrink(),
      };
}

// -----------------------------------------------------------------------------
// Shared pieces
// -----------------------------------------------------------------------------

String? _detail(Map<String, String> values, String field) {
  final v = values[field]?.trim();
  return v == null || v.isEmpty ? null : v;
}

Set<String> _ticked(Map<String, String> values, String field) => {
      for (final item in (_detail(values, field) ?? '').split(','))
        if (item.trim().isNotEmpty) item.trim(),
    };

/// Saves and confirms with a short message; failures are reported, not
/// thrown.
Future<bool> _saveWithToast(
    BuildContext context, SaveDetails onSave, Map<String, String> changed,
    {String done = 'Saved & encrypted'}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await onSave(changed);
    messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } catch (_) {
    messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't save. Please try again.")));
    return false;
  }
}

/// One box in a [_PromptDialog].
class _PromptField {
  const _PromptField(this.label,
      {this.hint, this.initial = '', this.maxLines = 1, this.number = false});
  final String? label;
  final String? hint;
  final String initial;
  final int maxLines;
  final bool number;
}

/// A small dialog that owns its text boxes, so they are disposed only once
/// the dialog has fully closed. Pops with the trimmed values, or null.
class _PromptDialog extends StatefulWidget {
  const _PromptDialog({
    required this.title,
    required this.fields,
    this.suggestions = const [],
  });

  final String title;
  final List<_PromptField> fields;

  /// Names offered for the first box (e.g. the family's people).
  final List<String> suggestions;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _controllers = [
    for (final f in widget.fields) TextEditingController(text: f.initial),
  ];

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, f) in widget.fields.indexed) ...[
              if (i > 0) const SizedBox(height: 10),
              TextField(
                controller: _controllers[i],
                autofocus: i == 0,
                minLines: 1,
                maxLines: f.maxLines,
                keyboardType: f.number ? TextInputType.number : null,
                textCapitalization: TextCapitalization.sentences,
                decoration:
                    InputDecoration(labelText: f.label, hintText: f.hint),
              ),
            ],
            if (widget.suggestions.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('From your people',
                  style: TextStyle(fontSize: 12, color: TijoriTheme.muted)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in widget.suggestions.take(8))
                    ActionChip(
                      label: Text(s),
                      onPressed: () => _controllers.first.text = s,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(
              context, [for (final c in _controllers) c.text.trim()]),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Asks for a short text. Returns null if cancelled or empty.
Future<String?> _askText(
  BuildContext context, {
  required String title,
  String? hint,
  String initial = '',
  int maxLines = 1,
  List<String> suggestions = const [],
}) async {
  final result = await showDialog<List<String>>(
    context: context,
    builder: (_) => _PromptDialog(
      title: title,
      fields: [
        _PromptField(null, hint: hint, initial: initial, maxLines: maxLines)
      ],
      suggestions: suggestions,
    ),
  );
  final text = result?.first ?? '';
  return text.isEmpty ? null : text;
}

class _Metric {
  const _Metric(this.label, this.value, this.note, {this.warn = false});
  final String label;
  final String value;
  final String note;
  final bool warn;
}

class _MetricsRow extends StatelessWidget {
  const _MetricsRow(this.metrics);
  final List<_Metric> metrics;

  @override
  Widget build(BuildContext context) {
    return ResponsiveGrid(
      minItemWidth: 150,
      spacing: 10,
      children: [
        for (final m in metrics)
          Surface(
            radius: 16,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.label,
                    style: const TextStyle(
                        fontSize: 12, color: TijoriTheme.muted)),
                const SizedBox(height: 4),
                Text(
                  m.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: m.warn ? const Color(0xFFB4532A) : TijoriTheme.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(m.note,
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF117A85))),
              ],
            ),
          ),
      ],
    );
  }
}

class _Notice {
  const _Notice(this.icon, this.title, this.detail, this.action, this.onTap,
      {this.important = true});
  final IconData icon;
  final String title;
  final String detail;
  final String action;
  final VoidCallback onTap;
  final bool important;
}

/// "Tijori noticed": the few things worth doing next.
class _NoticedCard extends StatelessWidget {
  const _NoticedCard(this.notices);
  final List<_Notice> notices;

  @override
  Widget build(BuildContext context) {
    final important = notices.where((n) => n.important).length;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: Overline('Tijori noticed')),
              if (important > 0)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF0E7),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text('$important important',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFAA6134))),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            notices.isEmpty
                ? 'Nothing needs attention right now'
                : notices.length == 1
                    ? 'One thing deserves attention'
                    : '${notices.length} things deserve attention',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          for (final n in notices) ...[
            const Divider(height: 22),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(n.icon,
                    color: n.important
                        ? const Color(0xFFE08A1E)
                        : TijoriTheme.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(n.title,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(n.detail,
                          style: const TextStyle(
                              fontSize: 12.5, color: TijoriTheme.muted)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: _softButton.copyWith(
                    visualDensity: VisualDensity.compact,
                    padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 14)),
                  ),
                  onPressed: n.onTap,
                  child: Text(n.action),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Notices from the record's missing readiness items.
List<_Notice> _readinessNotices(
    RecordReadiness readiness, ValueChanged<RecordSpot> onGo,
    {int max = 2, Set<String> skip = const {}}) {
  return [
    for (final m
        in readiness.missing.where((m) => !skip.contains(m.label)).take(max))
      _Notice(
        m.isLink ? Icons.link : Icons.edit_note,
        m.isLink ? '${m.label} not connected' : '${m.label} is missing',
        m.isLink
            ? 'Connect it so your family finds everything together.'
            : 'Your family may need this detail.',
        m.isLink ? 'Connect' : 'Add',
        () => onGo(m.isLink ? RecordSpot.documents : RecordSpot.edit),
        important: m.weight >= 15,
      ),
  ];
}

/// A tickable list stored as one detail ("Sale deed, Index II").
class _Checklist extends StatelessWidget {
  const _Checklist({
    super.key,
    required this.overline,
    required this.title,
    required this.subtitle,
    required this.items,
    required this.ticked,
    required this.onChanged,
    this.auto = const {},
  });

  final String overline;
  final String title;
  final String subtitle;
  final List<(String, String)> items;
  final Set<String> ticked;
  final ValueChanged<Set<String>> onChanged;

  /// Items the app checks by itself. A known result can't be ticked by hand;
  /// an unknown one ([AutoCheck.done] null) can, with the note as a hint.
  final Map<String, AutoCheck> auto;

  bool _isDone(String item) => auto[item]?.done ?? ticked.contains(item);

  @override
  Widget build(BuildContext context) {
    final done = items.where((i) => _isDone(i.$1)).length;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Overline(overline)),
              Text('$done / ${items.length}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, color: TijoriTheme.accent)),
            ],
          ),
          const SizedBox(height: 4),
          Text(title,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Text(subtitle,
              style: const TextStyle(fontSize: 12.5, color: TijoriTheme.muted)),
          const SizedBox(height: 8),
          ProgressTrack(value: items.isEmpty ? 0 : done / items.length),
          const SizedBox(height: 4),
          for (final (item, tag) in items)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              value: _isDone(item),
              title: Text(item),
              subtitle: switch (auto[item]) {
                null => null,
                final check => Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        check.done == null
                            ? Icons.info_outline
                            : check.done!
                                ? Icons.auto_awesome
                                : Icons.error_outline,
                        size: 14,
                        color: check.done == false
                            ? const Color(0xFFB4532A)
                            : TijoriTheme.accent,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          check.done == null
                              ? check.note
                              : 'Checked automatically · ${check.note}',
                          style: TextStyle(
                              fontSize: 12,
                              color: check.done == false
                                  ? const Color(0xFFB4532A)
                                  : TijoriTheme.muted),
                        ),
                      ),
                    ],
                  ),
              },
              secondary: Text(tag,
                  style:
                      const TextStyle(fontSize: 12, color: TijoriTheme.muted)),
              onChanged: auto[item]?.done != null
                  ? null
                  : (v) {
                      final next = {...ticked};
                      v == true ? next.add(item) : next.remove(item);
                      onChanged({
                        for (final (i, _) in items)
                          if (next.contains(i)) i,
                      });
                    },
            ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.overline,
    required this.headline,
    required this.line,
    required this.icon,
    required this.chips,
    this.warm = false,
  });

  final String overline;
  final String headline;
  final String line;
  final IconData icon;
  final List<String> chips;

  /// Pets: peach instead of navy.
  final bool warm;

  @override
  Widget build(BuildContext context) {
    final ink = warm ? const Color(0xFF56382A) : Colors.white;
    final soft = warm ? const Color(0xFF8A644B) : const Color(0xFFD8E6FF);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          colors: warm
              ? const [Color(0xFFFFF3E7), Color(0xFFF6DACA)]
              : const [Color(0xFF15294D), Color(0xFF2454A4)],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Overline(overline,
                    color: warm
                        ? const Color(0xFFAC6A47)
                        : const Color(0xFFA6C4FF)),
                const SizedBox(height: 8),
                Text(headline,
                    style: TextStyle(
                        color: ink,
                        fontSize: 24,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6)),
                const SizedBox(height: 8),
                Text(line, style: TextStyle(color: soft, height: 1.35)),
                if (chips.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final c in chips)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(99),
                            color: warm
                                ? const Color(0x8AFFFFFF)
                                : const Color(0x19FFFFFF),
                            border: Border.all(
                                color: warm
                                    ? const Color(0xFFCC977C)
                                    : const Color(0x4CFFFFFF)),
                          ),
                          child: Text(c,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: warm
                                      ? const Color(0xFF81503A)
                                      : Colors.white)),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Icon(icon,
              size: 64,
              color: warm ? const Color(0xFFC98A66) : const Color(0x66FFFFFF)),
        ],
      ),
    );
  }
}

String _today() => DateFormat('d MMM yyyy').format(DateTime.now());

Widget _gap(Widget child) =>
    Padding(padding: const EdgeInsets.only(bottom: 16), child: child);

/// Two sections side by side on wide screens (left a little wider), one
/// under the other on phones.
Widget _pair(Widget left, Widget right) => LayoutBuilder(
      builder: (context, c) => c.maxWidth < 860
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [left, const SizedBox(height: 16), right],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 23, child: left),
                const SizedBox(width: 16),
                Expanded(flex: 17, child: right),
              ],
            ),
    );

/// Light buttons for secondary actions ("Connect", "Review", "Add routine").
final _softButton = FilledButton.styleFrom(
  backgroundColor: const Color(0xFFEDF2FA),
  foregroundColor: const Color(0xFF28456E),
  elevation: 0,
);

// -----------------------------------------------------------------------------
// Property: a living asset page
// -----------------------------------------------------------------------------

enum PropertyScenario { rent, sell, cash }

/// Rent / sell / need-cash figures for the property explorer.
class PropertyFigures {
  const PropertyFigures({
    required this.value,
    required this.loan,
    required this.monthlyRent,
    required this.cashNeeded,
  });

  final double value;
  final double loan;
  final double monthlyRent;
  final double cashNeeded;

  /// Assumed yearly cost of owning (maintenance, tax, repairs): 1.5% of value.
  double get yearlyCosts => value * 0.015;
  double get netYearlyRent => monthlyRent * 12 - yearlyCosts;
  double get equity => value - loan;

  (String, String, String) describe(PropertyScenario s) => switch (s) {
        PropertyScenario.rent => (
            'Estimated net yearly rent',
            formatRupeesShort(netYearlyRent),
            '${formatRupeesShort(monthlyRent * 12)} rent a year, less about '
                '${formatRupeesShort(yearlyCosts)} (1.5% of value) for '
                'upkeep and tax. Before income tax and loan payments.'
          ),
        PropertyScenario.sell => (
            'Estimated equity if sold',
            formatRupeesShort(equity),
            'Value less the outstanding loan. Brokerage, capital-gains tax '
                'and other selling costs are not deducted.'
          ),
        PropertyScenario.cash => (
            'Equity against ${formatRupeesShort(cashNeeded)} needed',
            formatRupeesShort(equity),
            equity >= cashNeeded
                ? 'There is enough equity, but selling or borrowing against '
                    'a home takes time. Keep quick cash elsewhere too.'
                : 'Equity is below what is needed. Look at other savings '
                    'first.'
          ),
      };
}

class PropertyExperience extends StatefulWidget {
  const PropertyExperience({
    super.key,
    required this.record,
    required this.values,
    required this.readiness,
    required this.onSave,
    required this.onGo,
  });

  final Record record;
  final Map<String, String> values;
  final RecordReadiness readiness;
  final SaveDetails onSave;
  final ValueChanged<RecordSpot> onGo;

  static const papers = [
    ('Sale deed', 'Ownership'),
    ('Index II', 'Registration'),
    ('Society share certificate', 'Society'),
    ('Latest property tax receipt', 'Tax'),
    ('Nomination', 'Continuity'),
    ('Updated valuation', 'Financial'),
  ];

  @override
  State<PropertyExperience> createState() => _PropertyExperienceState();
}

class _PropertyExperienceState extends State<PropertyExperience> {
  final _explorerKey = GlobalKey();
  final _papersKey = GlobalKey();
  late final _value = TextEditingController(text: _lakh('Estimated value'));
  final _loan = TextEditingController();
  late final _rent = TextEditingController(
      text: _plain(parseRupees(widget.values['Expected monthly rent'])));
  final _need = TextEditingController(text: '5');
  PropertyScenario _scenario = PropertyScenario.rent;

  /// Outstanding amount of loans connected to this property, if any.
  double? _linkedLoan;

  String _lakh(String field) {
    final v = parseRupees(widget.values[field]);
    return v == null ? '' : _plain(v / 1e5);
  }

  static String _plain(double? v) => v == null
      ? ''
      : (v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString());

  @override
  void initState() {
    super.initState();
    _loadLinkedLoan();
  }

  @override
  void dispose() {
    for (final c in [_value, _loan, _rent, _need]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Decrypts connected loan records on this device to find what is owed.
  Future<void> _loadLinkedLoan() async {
    final state = context.read<AppState>();
    final id = widget.record.id;
    final linked = {
      for (final l in state.familyLinks)
        if (l.fromRecord == id)
          l.toRecord
        else if (l.toRecord == id)
          l.fromRecord,
    };
    var total = 0.0;
    var found = false;
    for (final r in state.records) {
      if (!linked.contains(r.id) || r.category != 'loans') continue;
      try {
        final values = await state.decryptRecord(r);
        final owed = parseRupees(values['Outstanding amount']);
        if (owed != null) {
          total += owed;
          found = true;
        }
      } catch (_) {
        // Not readable on this device: leave it out.
      }
    }
    if (!mounted || !found) return;
    setState(() {
      _linkedLoan = total;
      if (_loan.text.isEmpty) _loan.text = _plain(total / 1e5);
    });
  }

  PropertyFigures get _figures => PropertyFigures(
        value: (double.tryParse(_value.text) ?? 0) * 1e5,
        loan: (double.tryParse(_loan.text) ?? 0) * 1e5,
        monthlyRent: double.tryParse(_rent.text) ?? 0,
        cashNeeded: (double.tryParse(_need.text) ?? 0) * 1e5,
      );

  void _scrollTo(GlobalKey key) {
    final target = key.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(target,
          duration: const Duration(milliseconds: 350), alignment: 0.1);
    }
  }

  Future<void> _saveDecision() async {
    final f = _figures;
    final label = switch (_scenario) {
      PropertyScenario.rent =>
        'Keep & rent (${formatRupeesShort(f.monthlyRent)}/month)',
      PropertyScenario.sell =>
        'Sell (equity about ${formatRupeesShort(f.equity)})',
      PropertyScenario.cash =>
        'Use for cash need of ${formatRupeesShort(f.cashNeeded)}',
    };
    await _saveWithToast(
        context,
        widget.onSave,
        {
          'Family decision': '$label · decided ${_today()}',
          if (f.monthlyRent > 0)
            'Expected monthly rent': groupIndian(f.monthlyRent.round()),
        },
        done: 'Decision saved & encrypted');
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.values;
    final value = parseRupees(v['Estimated value']);
    final rent = parseRupees(v['Expected monthly rent']);
    final decision = _detail(v, 'Family decision');
    final papers = _ticked(v, 'Papers verified');
    final location = _detail(v, 'Address / location');
    final notices = [
      ..._readinessNotices(widget.readiness, widget.onGo),
      if (papers.length < PropertyExperience.papers.length)
        _Notice(
          Icons.fact_check_outlined,
          '${PropertyExperience.papers.length - papers.length} papers not '
              'yet verified',
          'Tick the papers your family has checked and stored.',
          'Review',
          () => _scrollTo(_papersKey),
          important: false,
        ),
      if (decision == null)
        _Notice(
          Icons.lightbulb_outline,
          'Rent versus sell is worth exploring',
          'See the cash flow and equity with your own numbers.',
          'Explore',
          () => _scrollTo(_explorerKey),
          important: false,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _gap(_Banner(
          overline: 'One home. Many possibilities.',
          headline: 'More than a property record.',
          line: 'Know what it is worth, what is missing, what the family '
              'should do, and who can make it happen.',
          icon: Icons.house_outlined,
          chips: [
            if (location != null) location.split(',').last.trim(),
            if (widget.record.subtype.isNotEmpty) widget.record.subtype,
            if (decision != null) 'Decision: ${decision.split(' · ').first}',
          ],
        )),
        _gap(_MetricsRow([
          _Metric('Estimated value',
              value == null ? 'Add' : formatRupeesShort(value), 'Your estimate',
              warn: value == null),
          _Metric(
              'Outstanding loan',
              _linkedLoan == null
                  ? 'None linked'
                  : formatRupeesShort(_linkedLoan!),
              _linkedLoan == null
                  ? 'Connect a loan record'
                  : 'From linked loan'),
          _Metric('Monthly rent potential',
              rent == null ? '—' : formatRupeesShort(rent), 'Gross estimate'),
          if (readinessEnabled)
            _Metric('Readiness', '${widget.readiness.score}%',
                'Complete the gaps below'),
        ])),
        _gap(_pair(
          _NoticedCard(notices),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _atAGlance(),
              const SizedBox(height: 16),
              _timeline(value),
            ],
          ),
        )),
        _gap(_pair(
          _explorer(context),
          _Checklist(
            key: _papersKey,
            overline: 'Proof & paperwork',
            title: 'Is this property ready?',
            subtitle: 'Tick papers once the family has checked and stored '
                'them. Attach copies on the Documents tab.',
            items: PropertyExperience.papers,
            ticked: papers,
            onChanged: (next) => _saveWithToast(
                context, widget.onSave, {'Papers verified': next.join(', ')}),
          ),
        )),
      ],
    );
  }

  /// "At a glance": the few facts people ask about first.
  Widget _atAGlance() {
    final v = widget.values;
    final price = parseRupees(v['Purchase price']);
    final facts = [
      ('Type', widget.record.subtype.isEmpty ? null : widget.record.subtype),
      ('Whose', _detail(v, 'Belongs to') ?? 'Yours'),
      ('Bought', _detail(v, 'Acquisition date')),
      ('Purchase price', price == null ? null : formatRupeesShort(price)),
      ('Ownership', _detail(v, 'Ownership status')),
      ('Use', _detail(v, 'Property use')),
    ];
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline('Kya Hai · Your information'),
          const SizedBox(height: 4),
          const Text('At a glance',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          ResponsiveGrid(
            minItemWidth: 130,
            spacing: 10,
            children: [
              for (final (label, value) in facts)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7F9FE),
                    border: Border.all(color: TijoriTheme.line),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label.toUpperCase(),
                          style: const TextStyle(
                              fontSize: 10.5,
                              letterSpacing: 0.8,
                              fontWeight: FontWeight.w800,
                              color: TijoriTheme.muted)),
                      const SizedBox(height: 3),
                      Text(value ?? 'Not added',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: value == null
                                  ? TijoriTheme.muted
                                  : TijoriTheme.ink)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => widget.onGo(RecordSpot.edit),
              child: const Text('Update details'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _explorer(BuildContext context) {
    final f = _figures;
    final (label, number, explain) = f.describe(_scenario);
    Widget input(String label, TextEditingController c) => Expanded(
          child: TextField(
            controller: c,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: label, isDense: true),
          ),
        );
    final saved = _detail(widget.values, 'Family decision');
    return Surface(
      key: _explorerKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline('Explore possibilities'),
          const SizedBox(height: 4),
          const Text('What would you like to do with this home?',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const Text('Change the numbers — the result updates at once.',
              style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (s, text) in const [
                (PropertyScenario.rent, 'Keep & rent'),
                (PropertyScenario.sell, 'Sell'),
                (PropertyScenario.cash, 'Need cash'),
              ])
                ChoiceChip(
                  label: Text(text),
                  selected: _scenario == s,
                  onSelected: (_) => setState(() => _scenario = s),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(children: [
            input('Value (₹ lakh)', _value),
            const SizedBox(width: 10),
            input('Loan due (₹ lakh)', _loan),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            input('Monthly rent (₹)', _rent),
            const SizedBox(width: 10),
            if (_scenario == PropertyScenario.cash)
              input('Cash needed (₹ lakh)', _need)
            else
              const Spacer(),
          ]),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFEDF3FF),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label.toUpperCase(),
                    style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 1,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.muted)),
                const SizedBox(height: 2),
                Text(number,
                    style: const TextStyle(
                        fontSize: 28, fontWeight: FontWeight.w800)),
                Text(explain,
                    style: const TextStyle(
                        fontSize: 12.5, color: TijoriTheme.muted)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            saved == null
                ? 'Illustrations only — not tax or investment advice.'
                : 'Saved: $saved',
            style: const TextStyle(fontSize: 12, color: TijoriTheme.muted),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _saveDecision,
              child: const Text('Save this decision'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _timeline(double? value) {
    final v = widget.values;
    final acquired = _detail(v, 'Acquisition date');
    final price = parseRupees(v['Purchase price']);
    final next = widget.readiness.missing.isEmpty
        ? 'Keep the details up to date'
        : 'Add ${widget.readiness.missing.first.label.toLowerCase()}';
    final events = [
      (
        acquired == null ? 'Acquired' : 'Acquired · $acquired',
        price == null
            ? 'Add the purchase price to see how it has grown'
            : 'Bought for ${formatRupeesShort(price)}'
      ),
      (
        'Today',
        value == null
            ? 'Add an estimated value'
            : 'Estimated at ${formatRupeesShort(value)}'
                '${price != null && price > 0 ? ' · ${((value / price - 1) * 100).round()}% since purchase' : ''}'
      ),
      ('Next · Protect continuity', next),
    ];
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Overline("This home's journey"),
          const SizedBox(height: 4),
          const Text('A living timeline',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          for (final (i, (title, detail)) in events.indexed)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 22,
                    child: Column(
                      children: [
                        Container(
                          width: 11,
                          height: 11,
                          margin: const EdgeInsets.only(top: 4),
                          decoration: BoxDecoration(
                            color: i == events.length - 1
                                ? Colors.white
                                : TijoriTheme.accent,
                            border:
                                Border.all(color: TijoriTheme.accent, width: 2),
                            shape: BoxShape.circle,
                          ),
                        ),
                        if (i < events.length - 1)
                          Expanded(
                            child: Container(
                                width: 2, color: const Color(0xFFC7D7F8)),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          Text(detail,
                              style: const TextStyle(
                                  fontSize: 12.5, color: TijoriTheme.muted)),
                        ],
                      ),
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

// -----------------------------------------------------------------------------
// Pets: care and companionship
// -----------------------------------------------------------------------------

class PetExperience extends StatelessWidget {
  const PetExperience({
    super.key,
    required this.record,
    required this.values,
    required this.readiness,
    required this.onSave,
    required this.onGo,
  });

  final Record record;
  final Map<String, String> values;
  final RecordReadiness readiness;
  final SaveDetails onSave;
  final ValueChanged<RecordSpot> onGo;

  String get _name =>
      _detail(values, 'Pet name') ??
      (record.title.isNotEmpty ? record.title : 'Your pet');

  /// "5 years old" from the date of birth, if it can be read.
  String? get _age {
    final born = parseFieldDate(values['Date of birth'] ?? '');
    if (born == null) return null;
    final now = DateTime.now();
    var years = now.year - born.year;
    if (now.month < born.month ||
        (now.month == born.month && now.day < born.day)) {
      years--;
    }
    if (years >= 1) return '$years year${years == 1 ? '' : 's'} old';
    final months = (now.difference(born).inDays / 30.4).floor();
    return '$months month${months == 1 ? '' : 's'} old';
  }

  List<String> get _memories => [
        for (final line in (_detail(values, 'Memories') ?? '').split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ];

  Future<void> _chooseCaregiver(BuildContext context) async {
    final people = [
      for (final c in context.read<AppState>().contacts)
        if (c.name.trim().isNotEmpty) c.name.trim(),
    ];
    final name = await _askText(
      context,
      title: "Who looks after $_name if you can't?",
      hint: 'Name and phone',
      initial: _detail(values, 'Backup caregiver') ?? '',
      suggestions: people,
    );
    if (name != null && context.mounted) {
      await _saveWithToast(context, onSave, {'Backup caregiver': name},
          done: 'Backup caregiver saved');
    }
  }

  Future<void> _editRoutine(BuildContext context) async {
    final routine = await _askText(
      context,
      title: "$_name's daily routine",
      hint: '7 AM walk · ball after lunch · 6 PM stroll',
      initial: _detail(values, 'Daily routine') ?? '',
      maxLines: 4,
    );
    if (routine != null && context.mounted) {
      await _saveWithToast(context, onSave, {'Daily routine': routine});
    }
  }

  Future<void> _addMemory(BuildContext context) async {
    final memory = await _askText(
      context,
      title: 'A memory with $_name',
      hint: 'The first day home, a favourite walk…',
      maxLines: 3,
    );
    if (memory != null && context.mounted) {
      final lines = [
        ..._memories,
        '${_today()} — ${memory.replaceAll('\n', ' ')}'
      ];
      await _saveWithToast(context, onSave, {'Memories': lines.join('\n')},
          done: 'Memory saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final openTasks = state.activities
        .where((a) => a.recordId == record.id && !a.isDone)
        .length;
    final vaccination = _detail(values, 'Next vaccination');
    final vaccinationDate = parseFieldDate(vaccination ?? '');
    final daysToVaccine = vaccinationDate?.difference(DateTime.now()).inDays;
    final backup = _detail(values, 'Backup caregiver');
    final vet = _detail(values, 'Veterinarian');
    final routine = _detail(values, 'Daily routine');
    final favourite = _detail(values, 'Favourite things');
    final memories = _memories;

    final notices = [
      if (backup == null)
        _Notice(
            Icons.volunteer_activism_outlined,
            'No backup caregiver yet',
            "Who takes $_name home if you are unavailable?",
            'Choose',
            () => _chooseCaregiver(context)),
      if (daysToVaccine != null && daysToVaccine <= 30)
        _Notice(
          Icons.vaccines_outlined,
          daysToVaccine < 0
              ? 'Vaccination is overdue'
              : 'Vaccination due in $daysToVaccine day${daysToVaccine == 1 ? '' : 's'}',
          'Book the vet and add a task so nobody forgets.',
          'Plan',
          () => onGo(RecordSpot.todo),
        ),
      ..._readinessNotices(readiness, onGo,
          max: 1, skip: const {'Backup caregiver'}),
    ];

    final memoryLane = Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline('Memory lane'),
          const SizedBox(height: 4),
          const Text('Our little moments',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (memories.isEmpty)
            const Text('No memories yet. The first day home? A favourite walk?',
                style: TextStyle(color: TijoriTheme.muted))
          else
            for (final m in memories.reversed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.favorite, color: Color(0xFFE0A87F)),
                title: Text(m),
              ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.favorite_border),
              label: const Text('Save a memory'),
              onPressed: () => _addMemory(context),
            ),
          ),
        ],
      ),
    );

    Widget careCard(IconData icon, String title, String body, String action,
            VoidCallback onTap,
            {bool primary = false}) =>
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 30, color: const Color(0xFFC98A66)),
              const SizedBox(height: 8),
              Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(body,
                  style: const TextStyle(
                      fontSize: 13, color: TijoriTheme.muted, height: 1.35)),
              const SizedBox(height: 10),
              primary
                  ? FilledButton(onPressed: onTap, child: Text(action))
                  : FilledButton(
                      style: _softButton,
                      onPressed: onTap,
                      child: Text(action)),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _gap(_Banner(
          warm: true,
          overline: 'A promise of lifelong care',
          headline: "$_name isn't a record.\n$_name is family.",
          line: [
            if (_detail(values, 'Breed / species') case final breed?) breed,
            if (_age case final age?) age,
            if (favourite != null) 'Loves $favourite',
          ].join(' · '),
          icon: Icons.pets,
          chips: [
            if (vaccination != null) 'Vaccine due $vaccination',
            if (routine != null) 'Care plan',
            if (backup == null) 'Backup caregiver needed',
          ],
        )),
        _gap(_MetricsRow([
          _Metric(
              'Upcoming care', vaccination ?? 'Add date', 'Next vaccination',
              warn: vaccination == null),
          _Metric('Backup caregiver', backup ?? 'Missing',
              backup == null ? 'Most important gap' : 'Ready to step in',
              warn: backup == null),
          _Metric('Care tasks left', '$openTasks', 'On the to-do list'),
          if (readinessEnabled)
            _Metric('Readiness', '${readiness.score}%', 'Of what matters'),
        ])),
        _gap(_pair(_NoticedCard(notices), memoryLane)),
        // Three across on desktop, one under the other on phones.
        _gap(ResponsiveGrid(
          minItemWidth: 340,
          children: [
            careCard(
              Icons.wb_sunny_outlined,
              'Happy routine',
              routine ??
                  'Walks, meals, play — write it down for whoever '
                      'looks after $_name.',
              routine == null ? 'Add routine' : 'Edit routine',
              () => _editRoutine(context),
            ),
            careCard(
              Icons.medical_services_outlined,
              'Health & vet',
              [
                vet == null ? 'No vet added yet' : 'Vet: $vet',
                if (vaccination != null) 'Next vaccine: $vaccination',
              ].join(' · '),
              'Update health',
              () => onGo(RecordSpot.edit),
            ),
            careCard(
              Icons.favorite_border,
              "If we're unavailable",
              backup == null
                  ? 'Who takes $_name home, knows the medicines and can '
                      'reach the vet?'
                  : '$backup will step in.',
              backup == null ? 'Choose caregiver' : 'Change caregiver',
              () => _chooseCaregiver(context),
              primary: backup == null,
            ),
          ],
        )),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Investments: money with a purpose
// -----------------------------------------------------------------------------

/// What the automatic nomination checks need, gathered on this device from
/// the family's own records (decrypted locally).
class NominationFacts {
  const NominationFacts({
    this.willTexts = const [],
    this.people = const [],
    this.sharedWith = const {},
    this.accounts = const [],
  });

  /// Everything written in the family's will records.
  final List<String> willTexts;
  final List<Person> people;

  /// Emails this record is shared with.
  final Set<String> sharedWith;

  /// Every account and policy that has a nominee field.
  final List<({String title, String? nominee})> accounts;
}

/// Categories whose records carry a "Nominee".
const _nomineeCategories = {'bank', 'investments', 'savings', 'insurance'};

class InvestmentExperience extends StatefulWidget {
  const InvestmentExperience({
    super.key,
    required this.record,
    required this.values,
    required this.readiness,
    required this.onSave,
    required this.onGo,
    @visibleForTesting this.facts,
  });

  final Record record;
  final Map<String, String> values;
  final RecordReadiness readiness;
  final SaveDetails onSave;
  final ValueChanged<RecordSpot> onGo;

  /// Already-gathered facts (tests); normally gathered on open.
  final NominationFacts? facts;

  static const nominationChecks = [
    ('Nominee registered with the platform', 'Platform'),
    ('Nominee matches the will', 'Succession'),
    ('Nominee knows this investment exists', 'Family'),
  ];

  @override
  State<InvestmentExperience> createState() => _InvestmentExperienceState();
}

class _InvestmentExperienceState extends State<InvestmentExperience> {
  final _need = TextEditingController(text: '1');
  late NominationFacts? _facts = widget.facts;

  @override
  void initState() {
    super.initState();
    if (_facts == null) _gatherFacts();
  }

  /// Reads the will, people, shares and other accounts — all on this
  /// device. Records this device can't open are skipped.
  Future<void> _gatherFacts() async {
    final state = context.read<AppState>();
    final wills = <String>[];
    final accounts = <({String title, String? nominee})>[];
    for (final r in state.records) {
      if (r.category != 'wills' && !_nomineeCategories.contains(r.category)) {
        continue;
      }
      final Map<String, String> values;
      if (r.id == widget.record.id) {
        values = widget.values;
      } else {
        try {
          values = await state.decryptRecord(r);
        } catch (_) {
          continue;
        }
      }
      if (r.category == 'wills') {
        wills.add(values.values.join('\n'));
      } else {
        final title = r.title.isNotEmpty
            ? r.title
            : r.subtype.isNotEmpty
                ? r.subtype
                : state.categoryName(r.category);
        accounts.add((title: title, nominee: _detail(values, 'Nominee')));
      }
    }
    Set<String> shared = const {};
    try {
      shared = {
        for (final g in await state.loadRecordShares(widget.record.id)) g.email,
      };
    } catch (_) {
      // Offline: the share check stays unknown.
    }
    if (!mounted) return;
    setState(() => _facts = NominationFacts(
          willTexts: wills,
          people: [
            for (final c in state.contacts) (name: c.name, email: c.email),
          ],
          sharedWith: shared,
          accounts: accounts,
        ));
  }

  @override
  void dispose() {
    _need.dispose();
    super.dispose();
  }

  Future<void> _setGoal() async {
    final v = widget.values;
    final result = await showDialog<List<String>>(
      context: context,
      builder: (_) => _PromptDialog(
        title: 'What is this money for?',
        fields: [
          _PromptField('Goal',
              hint: "Riya's education",
              initial: _detail(v, 'Use of money') ?? ''),
          _PromptField('Target amount',
              hint: '20 lakh',
              initial: _detail(v, 'Goal target amount') ?? '',
              number: true),
        ],
      ),
    );
    if (result == null || result.first.isEmpty || !mounted) return;
    await _saveWithToast(
      context,
      widget.onSave,
      {'Use of money': result[0], 'Goal target amount': result[1]},
      done: 'Goal saved & encrypted',
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.values;
    final current = parseRupees(v['Current value']);
    final invested = parseRupees(v['Invested amount']);
    final gain =
        current != null && invested != null ? current - invested : null;
    final nominee = _detail(v, 'Nominee');
    final goal = _detail(v, 'Use of money');
    final target = parseRupees(v['Goal target amount']);
    final checks = _ticked(v, 'Nominations verified');
    final facts = _facts;
    final willCheck =
        facts == null ? null : checkAgainstWill(nominee, facts.willTexts);
    final sharedCheck = facts == null
        ? null
        : checkShared(nominee, facts.people, facts.sharedWith);
    final review = parseFieldDate(v['Review date'] ?? '');
    final need = (double.tryParse(_need.text) ?? 0) * 1e5;

    final notices = [
      if (nominee == null)
        _Notice(
            Icons.person_off_outlined,
            'No nominee recorded',
            'Without one, your family may face a long claim process.',
            'Add',
            () => widget.onGo(RecordSpot.edit)),
      if (review != null && review.isBefore(DateTime.now()))
        _Notice(
            Icons.update,
            'Review date has passed',
            'Check the value, nominee and whether it still fits the goal.',
            'Update',
            () => widget.onGo(RecordSpot.edit)),
      if (goal == null)
        _Notice(
            Icons.flag_outlined,
            'No goal linked yet',
            'Give this money a job: education, emergency, retirement…',
            'Set goal',
            _setGoal,
            important: false),
      if (willCheck?.done == false)
        _Notice(
            Icons.gavel_outlined,
            'Nominee and will disagree',
            '${willCheck!.note} Your family could face a dispute — make them '
                'say the same thing.',
            'Review',
            () => widget.onGo(RecordSpot.edit)),
      if (sharedCheck?.done == false)
        _Notice(
            Icons.visibility_off_outlined,
            '${displayName(nominee!)} may not know this exists',
            'Share it in Tijori so they can find it when it matters.',
            'Share',
            () => widget.onGo(RecordSpot.people),
            important: false),
      ..._readinessNotices(widget.readiness, widget.onGo,
          max: 1, skip: const {'Nominee'}),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _gap(_Banner(
          overline: 'Beyond account balances',
          headline: 'Every investment has a job to do.',
          line: goal == null
              ? 'Link it to a family goal, keep the nominee right, and know '
                  'how quickly it can become cash.'
              : 'This one is for: $goal.',
          icon: Icons.insights,
          chips: [
            if (widget.record.subtype.isNotEmpty) widget.record.subtype,
            if (_detail(v, 'Institution / platform') != null)
              'Held on platform',
            if (nominee == null) 'Nominee review',
          ],
        )),
        _gap(_MetricsRow([
          _Metric(
              'Current value',
              current == null ? 'Add' : formatRupeesShort(current),
              'Your latest figure',
              warn: current == null),
          _Metric(
            'Gain',
            gain == null ? '—' : formatRupeesShort(gain),
            gain == null || invested == null || invested == 0
                ? 'Add invested amount'
                : '${gain >= 0 ? '+' : ''}${(gain / invested * 100).toStringAsFixed(1)}% on invested',
          ),
          _Metric('Nominee', nominee ?? 'Missing',
              nominee == null ? 'Most important gap' : 'Recorded',
              warn: nominee == null),
          if (readinessEnabled)
            _Metric(
                'Readiness', '${widget.readiness.score}%', 'Of what matters'),
        ])),
        _gap(_pair(
            _NoticedCard(notices),
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Overline("Your money's mission"),
                  const SizedBox(height: 4),
                  Text(goal ?? 'What is this investment for?',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  if (goal != null && target != null && current != null) ...[
                    ProgressTrack(
                        value: (current / target).clamp(0, 1), height: 9),
                    const SizedBox(height: 6),
                    Text(
                      '${formatRupeesShort(current)} of ${formatRupeesShort(target)}'
                      ' · ${(current / target * 100).clamp(0, 999).round()}%',
                      style: const TextStyle(color: TijoriTheme.muted),
                    ),
                  ] else
                    const Text(
                      'Money with a purpose is easier for your family to manage.',
                      style: TextStyle(color: TijoriTheme.muted),
                    ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonal(
                      onPressed: _setGoal,
                      child: Text(goal == null ? 'Set a goal' : 'Change goal'),
                    ),
                  ),
                ],
              ),
            ))),
        _gap(_pair(
            _Checklist(
              overline: readinessEnabled ? 'Family readiness' : 'Nominations',
              title: 'Nomination checks',
              subtitle: 'Tijori checks what it can from your will and '
                  'sharing; tick the rest yourself.',
              items: InvestmentExperience.nominationChecks,
              ticked: checks,
              auto: {
                if (willCheck != null) 'Nominee matches the will': willCheck,
                if (sharedCheck != null)
                  'Nominee knows this investment exists': sharedCheck,
              },
              onChanged: (next) => _saveWithToast(context, widget.onSave,
                  {'Nominations verified': next.join(', ')}),
            ),
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Overline('Scenario studio'),
                  const SizedBox(height: 4),
                  const Text('Need cash for a goal?',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _need,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                        labelText: 'Amount needed (₹ lakh)', isDense: true),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDF3FF),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: current == null
                        ? const Text('Add the current value to try this.')
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                need > current ? 'SHORT BY' : 'LEFT INVESTED',
                                style: const TextStyle(
                                    fontSize: 11,
                                    letterSpacing: 1,
                                    fontWeight: FontWeight.w800,
                                    color: TijoriTheme.muted),
                              ),
                              Text(
                                formatRupeesShort((current - need).abs()),
                                style: const TextStyle(
                                    fontSize: 28, fontWeight: FontWeight.w800),
                              ),
                              const Text(
                                'Before taxes, exit loads and lock-ins. Not '
                                'investment advice.',
                                style: TextStyle(
                                    fontSize: 12.5, color: TijoriTheme.muted),
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ))),
        _gap(_pair(
            _AccountsOverview(
              facts == null || facts.accounts.isEmpty
                  ? null
                  : NomineeOverview(facts.accounts),
            ),
            const Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Overline('Tijori tips'),
                  SizedBox(height: 8),
                  ResponsiveGrid(minItemWidth: 240, children: [
                    _Tip(Icons.verified_user_outlined, 'Nominee records',
                        'Keep nominations and your will saying the same thing.'),
                    _Tip(Icons.water_drop_outlined, 'Liquidity versus returns',
                        'Keep near-term needs separate from long-term investments.'),
                    _Tip(Icons.hub_outlined, 'See the whole picture',
                        'Review investments alongside loans, insurance and goals.'),
                  ]),
                ],
              ),
            ))),
      ],
    );
  }
}

/// Nominees across every account and policy, worked out on this device.
class _AccountsOverview extends StatelessWidget {
  const _AccountsOverview(this.overview);

  /// Null while gathering, or when there are no accounts.
  final NomineeOverview? overview;

  @override
  Widget build(BuildContext context) {
    final o = overview;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Overline('Across your accounts'),
          const SizedBox(height: 4),
          Text(
            o == null
                ? 'Checking your accounts…'
                : '${o.covered} of ${o.total} have a nominee',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          if (o != null) ...[
            const SizedBox(height: 8),
            ProgressTrack(value: o.total == 0 ? 0 : o.covered / o.total),
            const SizedBox(height: 10),
            for (final title in o.missing.take(4))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline,
                        size: 16, color: Color(0xFFB4532A)),
                    const SizedBox(width: 6),
                    Expanded(child: Text('$title — no nominee')),
                  ],
                ),
              ),
            if (o.missing.length > 4)
              Text('and ${o.missing.length - 4} more',
                  style: const TextStyle(color: TijoriTheme.muted)),
            if (o.byNominee.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('Nominees',
                  style: TextStyle(fontSize: 12, color: TijoriTheme.muted)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in o.byNominee.entries)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                          '${e.key} · ${e.value} account${e.value == 1 ? '' : 's'}'),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip(this.icon, this.title, this.detail);
  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: TijoriTheme.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(detail,
                      style: const TextStyle(
                          fontSize: 12.5, color: TijoriTheme.muted)),
                ],
              ),
            ),
          ],
        ),
      );
}
