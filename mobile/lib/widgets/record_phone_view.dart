import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/bank_badges.dart';
import '../core/screen_security.dart';
import '../models/type_spec_models.dart';
import '../screens/category_detail_screen.dart' show formatAmount;
import '../screens/lock_screen.dart' show confirmWithPassword;
import '../state/app_state.dart';
import 'record_form.dart' show fieldIcon, isSensitiveField, maskValue;

// A record's page on a phone: the blue summary card, value tiles, a grid of
// details, what's linked, and the four questions as a bottom bar.

const _ink = Color(0xFF14203A);
const _muted = Color(0xFF6B7488);
const _blue = Color(0xFF2F5BEA);
const _line = Color(0xFFE8ECF3);

/// One detail to show: its stored key, what it's called, and its value.
class RecordCell {
  const RecordCell(this.key, this.label, this.value,
      {this.masked = false, this.long = false, this.money = false,
      this.rate = false});
  final String key;
  final String label;
  final String value;

  /// Hidden until the eye is tapped (account numbers, phone numbers…).
  final bool masked;

  /// Too long for half the width (notes, addresses).
  final bool long;
  final bool money;
  final bool rate;

  /// The label for the small spaces of the summary card and the tiles:
  /// "Account number", "Approx. balance".
  String get shortLabel => label
      .replaceFirst(RegExp(r'^Masked ', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s*\(masked\)', caseSensitive: false), '')
      .replaceFirst(RegExp(r'^Approximate ', caseSensitive: false), 'Approx. ')
      .replaceFirstMapped(RegExp(r'^[a-z]'), (m) => m[0]!.toUpperCase());

  /// How the value reads: amounts with ₹, rates with %.
  String get shown {
    if (money) return formatAmount(value) ?? value;
    if (rate && double.tryParse(value.trim()) != null) return '${value.trim()}%';
    return value;
  }
}

/// The record's details split for the phone page: two for the summary card,
/// up to two value tiles, and the rest for the grid.
class RecordPicks {
  const RecordPicks(this.hero, this.tiles, this.rest);
  final List<RecordCell> hero;
  final List<RecordCell> tiles;
  final List<RecordCell> rest;

  static bool _isMoney(String key, FieldSpec? f) {
    if (f?.kind == 'amount') return true;
    if (f != null && f.kind != 'text' && f.kind != 'number') return false;
    final k = key.toLowerCase();
    if (k.contains('date') || k.contains('rate')) return false;
    return const [
      'amount', 'balance', 'value', 'premium', 'sum insured', 'price', 'emi',
      'outstanding', 'principal', 'salary', 'income',
    ].any(k.contains);
  }

  static bool _isRate(String key) =>
      RegExp(r'\brate\b', caseSensitive: false).hasMatch(key);

  static bool _isPlace(String key) {
    final k = key.toLowerCase();
    return const ['branch', 'city', 'location', 'address'].any(k.contains);
  }

  factory RecordPicks.of(TypeSpec? spec, Map<String, String>? values) {
    if (values == null) return const RecordPicks([], [], []);
    // The form's order first, then anything else the record holds.
    final order = <String>[
      if (spec != null)
        for (final f in spec.valueFields) f.key,
      for (final k in values.keys)
        if (spec?.field(k) == null) k,
    ];
    final cells = <RecordCell>[];
    for (final key in order) {
      final value = values[key]?.trim() ?? '';
      if (value.isEmpty) continue;
      final f = spec?.field(key);
      cells.add(RecordCell(
        key,
        f?.label ?? key,
        value,
        masked: f?.kind == 'masked' || isSensitiveField(key),
        long: f?.kind == 'long' || value.length > 48 || value.contains('\n'),
        money: _isMoney(key, f),
        rate: _isRate(key),
      ));
    }
    final hero = <RecordCell>[];
    final secret = cells.where((c) => c.masked && !c.long).firstOrNull;
    if (secret != null) hero.add(secret);
    bool plain(RecordCell c) =>
        !c.masked && !c.long && !c.money && !c.rate && c.value.length <= 28;
    final place = cells.where((c) => plain(c) && _isPlace(c.key)).firstOrNull ??
        cells.where(plain).firstOrNull;
    if (place != null) hero.add(place);
    final tiles = [
      for (final c in cells)
        if ((c.money || c.rate) && !c.long && !hero.contains(c)) c,
    ].take(2).toList();
    return RecordPicks(hero, tiles, [
      for (final c in cells)
        if (!hero.contains(c) && !tiles.contains(c)) c,
    ]);
  }
}

/// Showing a hidden number may need the password first (ADR-009); once
/// confirmed, others show without asking until Tijori locks.
Future<bool> _mayReveal(BuildContext context) async {
  final state = context.read<AppState?>();
  if (state != null &&
      state.passwordChecks.askBeforeReveal &&
      !state.revealAllowed) {
    final ok = await confirmWithPassword(context,
        reason: 'Showing hidden numbers needs your password.');
    if (!ok) return false;
    state.revealAllowed = true;
  }
  return true;
}

/// A value that may be hidden: dots and an eye, or the value (kept out of
/// screenshots while shown).
class _Secret extends StatefulWidget {
  const _Secret({required this.cell, required this.style, this.eye});
  final RecordCell cell;
  final TextStyle style;
  final Color? eye;

  @override
  State<_Secret> createState() => _SecretState();
}

class _SecretState extends State<_Secret> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.cell;
    if (!c.masked) {
      return SelectableText(c.shown, style: widget.style);
    }
    return Row(
      children: [
        Flexible(
          child: _shown
              ? SecureContent(
                  enabled: true,
                  child: SelectableText(c.value, style: widget.style),
                )
              : Text(maskValue(c.value),
                  maxLines: 1,
                  style: widget.style.copyWith(letterSpacing: 1)),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: _shown ? 'Hide' : 'Show',
          icon: Icon(
              _shown
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 22,
              color: widget.eye ?? _muted),
          onPressed: () async {
            if (!_shown && !await _mayReveal(context)) return;
            if (mounted) setState(() => _shown = !_shown);
          },
        ),
      ],
    );
  }
}

/// "▍Kya Hai / What do we have?" with Edit and Delete.
class RecordPhoneHeader extends StatelessWidget {
  const RecordPhoneHeader({
    super.key,
    required this.title,
    required this.line,
    required this.onEdit,
    required this.onDelete,
  });

  final String title;
  final String line;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back, color: _ink),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Container(
          width: 4,
          height: 44,
          decoration: BoxDecoration(
            color: _blue,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                      letterSpacing: -0.3)),
              Text(line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: _muted)),
            ],
          ),
        ),
        Tooltip(
          message: 'Edit',
          child: Material(
            color: const Color(0xFFE6ECFD),
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onEdit,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.edit_outlined, size: 19, color: _blue),
                    SizedBox(width: 6),
                    Text('Edit',
                        style: TextStyle(
                            color: _blue,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (onDelete != null)
          IconButton(
            tooltip: 'Delete record',
            icon: const Icon(Icons.delete_outline, color: Color(0xFFB3261E)),
            onPressed: onDelete,
          ),
      ],
    );
  }
}

/// The blue card: the bank's badge (or the category's icon), the name and
/// kind, "Encrypted", and two key details below.
class RecordHeroCard extends StatelessWidget {
  const RecordHeroCard({
    super.key,
    required this.name,
    required this.kind,
    required this.icon,
    required this.cells,
    this.bank,
  });

  final String name;
  final String kind;
  final IconData icon;
  final BankBadgeStyle? bank;
  final List<RecordCell> cells;

  @override
  Widget build(BuildContext context) {
    Widget cell(RecordCell c) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(c.shortLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 14, color: Colors.white.withValues(alpha: 0.85))),
            const SizedBox(height: 2),
            _Secret(
              cell: c,
              eye: Colors.white,
              style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                  color: Colors.white),
            ),
          ],
        );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0D3A9C), Color(0xFF1F55C9), Color(0xFF2E6BE0)],
        ),
        boxShadow: const [
          BoxShadow(
              color: Color(0x331F55C9), blurRadius: 22, offset: Offset(0, 10)),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -60,
            top: -40,
            child: Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.07), width: 26),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (bank != null)
                      BankBadge(bank!,
                          size: 64,
                          border: Colors.white.withValues(alpha: 0.35))
                    else
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                        child: Icon(icon, color: Colors.white, size: 32),
                      ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 23,
                                    height: 1.15,
                                    fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text(kind,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.9),
                                    fontSize: 16)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock_outline,
                              size: 14, color: Colors.white),
                          SizedBox(width: 5),
                          Text('Encrypted',
                              style: TextStyle(
                                  color: Colors.white, fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
                if (cells.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Divider(
                      height: 1, color: Colors.white.withValues(alpha: 0.2)),
                  const SizedBox(height: 12),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: cell(cells[0])),
                        if (cells.length > 1) ...[
                          Container(
                            width: 1,
                            margin: const EdgeInsets.symmetric(horizontal: 14),
                            color: Colors.white.withValues(alpha: 0.25),
                          ),
                          Expanded(child: cell(cells[1])),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Up to two value tiles ("Approx. balance ₹50,000", "Interest rate 2.5%").
class RecordValueTiles extends StatelessWidget {
  const RecordValueTiles({super.key, required this.tiles});
  final List<RecordCell> tiles;

  @override
  Widget build(BuildContext context) {
    Widget tile(RecordCell c) => Container(
          padding: const EdgeInsets.all(14),
          decoration: _card,
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.rate ? _blue : const Color(0xFFE6ECFD),
                ),
                child: Icon(
                    c.rate
                        ? Icons.percent_rounded
                        : Icons.account_balance_wallet_outlined,
                    color: c.rate ? Colors.white : _blue,
                    size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.shortLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: _muted)),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(c.shown,
                          style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: _ink)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
    return Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(width: 12),
          Expanded(child: tile(tiles[i])),
        ],
      ],
    );
  }
}

final _card = BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.circular(20),
  boxShadow: const [
    BoxShadow(color: Color(0x0D1F3C88), blurRadius: 16, offset: Offset(0, 6)),
  ],
);

/// "Account details": the remaining details two to a row, each with its
/// icon; long ones take the full width.
class RecordDetailGrid extends StatelessWidget {
  const RecordDetailGrid({
    super.key,
    required this.title,
    required this.cells,
    required this.loading,
    required this.onEdit,
  });

  final String title;
  final List<RecordCell> cells;
  final bool loading;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    Widget cell(RecordCell c) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(fieldIcon(c.key), size: 24, color: _ink),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: _muted)),
                    const SizedBox(height: 2),
                    _Secret(
                      cell: c,
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: _ink),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
    // Pairs, with long details on their own row.
    final rows = <List<RecordCell>>[];
    RecordCell? waiting;
    for (final c in cells) {
      if (c.long) {
        if (waiting != null) rows.add([waiting]);
        waiting = null;
        rows.add([c]);
      } else if (waiting == null) {
        waiting = c;
      } else {
        rows.add([waiting, c]);
        waiting = null;
      }
    }
    if (waiting != null) rows.add([waiting]);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      decoration: _card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.playlist_add, color: _blue, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: _ink)),
              ),
            ],
          ),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (cells.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('No more details on this record yet.',
                        style: TextStyle(color: _muted)),
                  ),
                  if (onEdit != null)
                    TextButton(
                        onPressed: onEdit, child: const Text('Add details')),
                ],
              ),
            )
          else
            for (var i = 0; i < rows.length; i++)
              Container(
                decoration: BoxDecoration(
                  border: i == rows.length - 1
                      ? null
                      : const Border(bottom: BorderSide(color: _line)),
                ),
                child: rows[i].length == 1
                    ? cell(rows[i][0])
                    : IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: cell(rows[i][0])),
                            Container(
                                width: 1,
                                margin: const EdgeInsets.symmetric(
                                    horizontal: 10),
                                color: _line),
                            Expanded(child: cell(rows[i][1])),
                          ],
                        ),
                      ),
              ),
        ],
      ),
    );
  }
}

/// "Linked to this record": open tasks, shared access and documents.
class RecordLinkedCard extends StatelessWidget {
  const RecordLinkedCard({
    super.key,
    required this.openTasks,
    required this.shares,
    required this.documents,
    required this.onTasks,
    required this.onShares,
    required this.onDocuments,
  });

  final int openTasks;
  final int? shares;
  final int? documents;
  final VoidCallback onTasks;
  final VoidCallback onShares;
  final VoidCallback onDocuments;

  @override
  Widget build(BuildContext context) {
    Widget row(Key key, IconData icon, String label, int? count,
            VoidCallback onTap, {bool last = false}) =>
        InkWell(
          key: key,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              border: last
                  ? null
                  : const Border(bottom: BorderSide(color: _line)),
            ),
            child: Row(
              children: [
                Icon(icon, size: 24, color: _ink),
                const SizedBox(width: 14),
                Expanded(
                    child: Text(label,
                        style: const TextStyle(fontSize: 16, color: _ink))),
                Text('${count ?? '–'}',
                    style: const TextStyle(
                        color: _blue,
                        fontSize: 18,
                        fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right_rounded, color: _ink),
              ],
            ),
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      decoration: _card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.hub_outlined, color: _blue, size: 26),
              SizedBox(width: 12),
              Expanded(
                child: Text('Linked to this record',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: _ink)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          row(const ValueKey('linked-tasks'), Icons.task_alt_outlined,
              'Open tasks', openTasks, onTasks),
          row(const ValueKey('open-share'), Icons.share_outlined,
              'Shared access', shares, onShares),
          row(const ValueKey('open-documents'), Icons.description_outlined,
              'Documents', documents, onDocuments,
              last: true),
        ],
      ),
    );
  }
}

/// The four questions as a bottom bar: Kya Hai, Kya Karna Hai, Kaun Karega,
/// Kab.
class RecordQuestionBar extends StatelessWidget {
  const RecordQuestionBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onTap,
  });

  /// (key name, icon, label) for each question.
  final List<(String, IconData, String)> items;

  /// The chosen one's key name; null when Share or Documents is open.
  final String? selected;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          boxShadow: const [
            BoxShadow(
                color: Color(0x141F3C88), blurRadius: 20, offset: Offset(0, 4)),
          ],
        ),
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) Container(width: 1, height: 44, color: _line),
              Expanded(
                child: InkWell(
                  key: ValueKey('question-${items[i].$1}'),
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => onTap(items[i].$1),
                  child: _BarItem(
                      icon: items[i].$2,
                      label: items[i].$3,
                      on: items[i].$1 == selected),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BarItem extends StatelessWidget {
  const _BarItem({required this.icon, required this.label, required this.on});
  final IconData icon;
  final String label;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final color = on ? _blue : _ink;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 10),
        Icon(icon, color: color, size: 26),
        const SizedBox(height: 3),
        SizedBox(
          height: 34,
          child: Text(label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(
                  fontSize: 12.5,
                  height: 1.2,
                  fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                  color: color)),
        ),
        Container(
          height: 4,
          width: 64,
          decoration: BoxDecoration(
            color: on ? _blue : Colors.transparent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ],
    );
  }
}

/// The page colour behind the phone layout.
const recordPhoneBackground = Color(0xFFF6F8FD);
