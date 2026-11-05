import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../models/activity_models.dart';
import '../models/models.dart';
import '../screens/record_detail_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'activity_widgets.dart';
import 'tijori_ui.dart';
import 'workflow_widgets.dart';

/// Kya Karna Hai: every family task in one view — four counts, then a
/// table (cards on a phone) with status tabs, filters and quick actions.
/// Task titles and notes are decrypted on this device only.
class TaskBoard extends StatefulWidget {
  const TaskBoard({
    super.key,
    this.initialTab = 'all',
    this.initialCategory = _anyCategory,
  });

  /// all | pending | progress | done.
  final String initialTab;
  final String initialCategory;

  @override
  State<TaskBoard> createState() => _TaskBoardState();
}

const _anyPriority = 'All priorities';
const _anyCategory = 'all';
const _anyone = 'Anyone';
const _anyDue = 'Any due date';
const _overdue = 'Overdue';
const _week = 'Next 7 days';
const _noDate = 'No date';
const _sortDue = 'Sort: Due date';
const _sortPriority = 'Sort: Priority';
const _sortAttention = 'Sort: Needs attention';

class _TaskBoardState extends State<TaskBoard> {
  final _search = TextEditingController();
  late String _tab = widget.initialTab;
  String _priority = _anyPriority;
  late String _category = widget.initialCategory;
  String _person = _anyone;
  String _due = _anyDue;
  String _sort = _sortDue;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
        _search.clear();
        _tab = 'all';
        _priority = _anyPriority;
        _category = _anyCategory;
        _person = _anyone;
        _due = _anyDue;
        _sort = _sortDue;
      });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final info = _BoardInfo(state, DateTime.now());
    final all = [...state.activities, ...state.assignedToMe];

    int count(bool Function(ActivityItem) f) => all.where(f).length;
    final pending = count(info.isPending);
    final progress = count(info.isInProgress);
    final done = count((a) => a.isDone);

    final people = {for (final a in all) info.doer(a)}.toList()..sort();
    if (!people.contains(_person)) _person = _anyone;
    final categories = {for (final a in all) info.categoryOf(a)}..remove('');
    if (_category != _anyCategory && !categories.contains(_category)) {
      _category = _anyCategory;
    }

    final q = _search.text.trim().toLowerCase();
    bool matches(ActivityItem a) {
      final inTab = switch (_tab) {
        'pending' => info.isPending(a),
        'progress' => info.isInProgress(a),
        'done' => a.isDone,
        _ => true,
      };
      if (!inTab) return false;
      if (_priority != _anyPriority && a.priority != _priority) return false;
      if (_category != _anyCategory && info.categoryOf(a) != _category) {
        return false;
      }
      if (_person != _anyone && info.doer(a) != _person) return false;
      final d = a.daysUntilDue(info.now);
      final dueOk = switch (_due) {
        _overdue => !a.isDone && d != null && d < 0,
        _week => d != null && d >= 0 && d <= 7,
        _noDate => a.due == null,
        _ => true,
      };
      if (!dueOk) return false;
      if (q.isEmpty) return true;
      return '${info.title(a)} ${a.notes} ${info.recordName(a)} '
              '${info.categoryName(a)} ${info.doer(a)}'
          .toLowerCase()
          .contains(q);
    }

    const far = 99999;
    int days(ActivityItem a) => a.daysUntilDue(info.now) ?? far;
    int rank(String p) => switch (p) { 'High' => 0, 'Medium' => 1, _ => 2 };
    final shown = all.where(matches).toList()
      ..sort((a, b) {
        // Finished work always sinks to the bottom.
        if (a.isDone != b.isDone) return a.isDone ? 1 : -1;
        return switch (_sort) {
          _sortPriority => rank(a.priority) != rank(b.priority)
              ? rank(a.priority).compareTo(rank(b.priority))
              : days(a).compareTo(days(b)),
          _sortAttention => info.attention(b).compareTo(info.attention(a)),
          _ => days(a).compareTo(days(b)),
        };
      });

    final filtered = q.isNotEmpty ||
        _tab != 'all' ||
        _priority != _anyPriority ||
        _category != _anyCategory ||
        _person != _anyone ||
        _due != _anyDue ||
        _sort != _sortDue;

    final width = MediaQuery.sizeOf(context).width;
    // The table needs room for its seven columns; cards below that.
    final table = width >= 1200;

    final filters = <Widget>[
      _Drop(
        value: _priority,
        items: {
          for (final p in const [_anyPriority, 'High', 'Medium', 'Low']) p: p
        },
        onChanged: (v) => setState(() => _priority = v),
      ),
      _Drop(
        value: _category,
        items: {
          _anyCategory: 'All categories',
          for (final c in categories) c: state.categoryName(c),
        },
        onChanged: (v) => setState(() => _category = v),
      ),
      _Drop(
        value: _person,
        items: {_anyone: _anyone, for (final p in people) p: p},
        onChanged: (v) => setState(() => _person = v),
      ),
      _Drop(
        value: _due,
        items: {
          for (final d in const [_anyDue, _overdue, _week, _noDate]) d: d
        },
        onChanged: (v) => setState(() => _due = v),
      ),
      _Drop(
        value: _sort,
        items: {
          for (final s in const [_sortDue, _sortPriority, _sortAttention]) s: s
        },
        onChanged: (v) => setState(() => _sort = v),
      ),
    ];

    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(
        isDense: true,
        prefixIcon: Icon(Icons.search, size: 20),
        hintText: 'Search task, card or person…',
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ResponsiveGrid(
          minItemWidth: 150,
          children: [
            _StatCard(
              icon: Icons.check_box_outlined,
              tint: const Color(0xFF2F6FE4),
              label: 'Total tasks',
              value: all.length,
              onTap: _reset,
            ),
            _StatCard(
              icon: Icons.outlined_flag,
              tint: const Color(0xFFD9485F),
              label: 'High priority',
              value: count((a) => !a.isDone && a.priority == 'High'),
              onTap: () => setState(() {
                _tab = 'all';
                _priority = 'High';
              }),
            ),
            _StatCard(
              icon: Icons.calendar_month_outlined,
              tint: const Color(0xFFD08A1E),
              label: 'Due in 7 days',
              value: count((a) {
                final d = a.daysUntilDue(info.now);
                return !a.isDone && d != null && d >= 0 && d <= 7;
              }),
              onTap: () => setState(() {
                _tab = 'all';
                _due = _week;
              }),
            ),
            _StatCard(
              icon: Icons.check_circle_outline,
              tint: const Color(0xFF2B8A3E),
              label: 'Completed',
              value: done,
              onTap: () => setState(() => _tab = 'done'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Surface(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Family tasks',
                                  style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: TijoriTheme.ink)),
                              SizedBox(height: 3),
                              Text('Every action is connected to its card',
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      color: TijoriTheme.muted)),
                            ],
                          ),
                        ),
                        if (filtered)
                          TextButton(
                              onPressed: _reset, child: const Text('Reset')),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final (id, label, n) in [
                            ('all', 'All', all.length),
                            ('pending', 'Pending', pending),
                            ('progress', 'In progress', progress),
                            ('done', 'Completed', done),
                          ])
                            _TabChip(
                              label: label,
                              count: n,
                              selected: _tab == id,
                              onTap: () => setState(() => _tab = id),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (table)
                      Row(
                        children: [
                          Expanded(flex: 4, child: search),
                          for (final f in filters) ...[
                            const SizedBox(width: 8),
                            Expanded(flex: 2, child: f),
                          ],
                        ],
                      )
                    else ...[
                      search,
                      const SizedBox(height: 10),
                      LayoutBuilder(builder: (context, box) {
                        // Two per row on a phone, three on a tablet.
                        final perRow = box.maxWidth >= 640 ? 3 : 2;
                        final w = (box.maxWidth - 8 * (perRow - 1)) / perRow;
                        return Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final f in filters)
                              SizedBox(width: w, child: f),
                          ],
                        );
                      }),
                    ],
                    const SizedBox(height: 16),
                  ],
                ),
              ),
              if (all.isEmpty)
                const _Note('No tasks yet. Add one with "Add task", or from '
                    'any record.')
              else if (shown.isEmpty)
                const _Note('Nothing matches. Try another tab or filter.')
              else if (table) ...[
                const _TableHeader(),
                for (var i = 0; i < shown.length; i++) ...[
                  if (i > 0) const Divider(height: 1, color: TijoriTheme.line),
                  _TaskLine(item: shown[i], info: info, table: true),
                ],
              ] else
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                  child: Column(
                    children: [
                      for (final a in shown) ...[
                        _TaskLine(item: a, info: info, table: false),
                        const SizedBox(height: 10),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ],
    );
  }
}

/// Lookups shared by the rows (record names, categories, who does it).
class _BoardInfo {
  _BoardInfo(this.state, this.now)
      : _records = {for (final r in state.records) r.id: r};

  final AppState state;
  final DateTime now;
  final Map<String, Record> _records;

  static const _inProgress = {'doing', 'waiting', 'evidence', 'review'};

  bool isInProgress(ActivityItem a) =>
      !a.isDone && _inProgress.contains(a.workflowStage);
  bool isPending(ActivityItem a) => !a.isDone && !isInProgress(a);

  Record? recordOf(ActivityItem a) => _records[a.recordId];

  String title(ActivityItem a) =>
      a.readable && a.title.isNotEmpty ? a.title : a.kind;

  String recordName(ActivityItem a) {
    final r = recordOf(a);
    if (r == null) {
      return a.recordTitle.isNotEmpty ? a.recordTitle : 'Family record';
    }
    if (r.title.isNotEmpty) return r.title;
    if (r.subtype.isNotEmpty) return r.subtype;
    return state.categoryName(r.category);
  }

  String categoryOf(ActivityItem a) =>
      recordOf(a)?.category ?? a.recordCategory;

  String categoryName(ActivityItem a) {
    final c = categoryOf(a);
    return c.isEmpty ? 'Family' : state.categoryName(c);
  }

  IconData iconOf(ActivityItem a) {
    final id = categoryOf(a);
    final c = state.categories.where((c) => c.id == id).firstOrNull;
    return ConnectedInformationRegistry.iconForCategory(c?.icon ?? '');
  }

  String get me => state.displayName.isEmpty ? 'You' : state.displayName;

  /// Who will do it: the assignee, else the owner (me).
  String doer(ActivityItem a) {
    if (!a.mine) return me; // someone else's task, assigned to me
    return a.assigneeName.isNotEmpty ? a.assigneeName : me;
  }

  String source(ActivityItem a) {
    if (!a.mine) return 'Assigned to you';
    if (a.instructionId != null) return 'From card';
    return 'Added by you';
  }

  String status(ActivityItem a) {
    if (a.isDone) return 'Completed';
    if (isInProgress(a)) {
      return switch (a.workflowStage) {
        'review' => a.mine ? 'Needs approval' : 'In review',
        'waiting' => 'Waiting',
        'evidence' => 'Evidence added',
        _ => 'In progress',
      };
    }
    return 'Pending';
  }

  /// Higher = deserves attention sooner.
  int attention(ActivityItem a) {
    if (a.isDone) return -1000;
    final d = a.daysUntilDue(now) ?? 999;
    var n = d < 0
        ? 42
        : d == 0
            ? 35
            : d <= 7
                ? 24
                : d <= 21
                    ? 10
                    : 0;
    if (a.priority == 'High') n += 22;
    if (a.mine && a.workflowStage == 'review') n += 26;
    if (!a.mine) n += 8;
    return n;
  }

  void openRecord(BuildContext context, ActivityItem a) {
    final r = recordOf(a);
    if (r == null) return;
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => RecordDetailScreen(record: r)));
  }
}

// Column widths of the table (flex), shared by the header and the rows.
const _flex = [40, 24, 11, 14, 17, 16, 15];
const _actionsWidth = 84.0;

class _TableHeader extends StatelessWidget {
  const _TableHeader();

  @override
  Widget build(BuildContext context) {
    const labels = [
      'TASK',
      'LINKED CARD',
      'PRIORITY',
      'DUE DATE',
      'WHO WILL DO IT',
      'SOURCE',
      'STATUS',
    ];
    return Container(
      color: const Color(0xFFF5F8FD),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              flex: _flex[i],
              child: Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(labels[i],
                    style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 1,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF7D8BA1))),
              ),
            ),
          const SizedBox(width: _actionsWidth),
        ],
      ),
    );
  }
}

class _TaskLine extends StatefulWidget {
  const _TaskLine(
      {required this.item, required this.info, required this.table});

  final ActivityItem item;
  final _BoardInfo info;
  final bool table;

  @override
  State<_TaskLine> createState() => _TaskLineState();
}

class _TaskLineState extends State<_TaskLine> {
  bool _busy = false;

  bool get _canEdit => widget.item.mine && widget.item.readable;

  Future<void> _toggle() async {
    setState(() => _busy = true);
    try {
      await context.read<AppState>().updateActivity(
            widget.item,
            status: widget.item.isDone ? 'Open' : 'Done',
          );
    } catch (_) {
      _say('Could not update. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this task?'),
        content: Text('"${widget.info.title(widget.item)}" will be removed. '
            'This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFC0392B)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().deleteActivity(widget.item);
    } catch (_) {
      _say('Could not delete. Try again.');
    }
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.item;
    final info = widget.info;

    final check = SizedBox(
      width: 28,
      height: 28,
      child: _busy
          ? const Padding(
              padding: EdgeInsets.all(5),
              child: CircularProgressIndicator(strokeWidth: 2))
          : Checkbox(
              value: a.isDone,
              onChanged: _canEdit ? (_) => _toggle() : null,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6)),
            ),
    );

    final task = InkWell(
      onTap: a.readable ? () => showTaskWorkflow(context, a) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            info.title(a),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.3,
              fontWeight: FontWeight.w800,
              color: a.isDone ? const Color(0xFF8F9AAB) : TijoriTheme.ink,
              decoration: a.isDone ? TextDecoration.lineThrough : null,
            ),
          ),
          if (a.readable && a.notes.trim().isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(a.notes.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11.5, height: 1.35, color: TijoriTheme.muted)),
          ],
        ],
      ),
    );

    final card = InkWell(
      onTap:
          info.recordOf(a) == null ? null : () => info.openRecord(context, a),
      child: Row(
        children: [
          IconTile(info.iconOf(a), size: 34, bg: const Color(0xFFEFF4FD)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(info.categoryName(a),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF2B4FA8))),
                Text(info.recordName(a),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF2B4FA8))),
              ],
            ),
          ),
        ],
      ),
    );

    final d = a.daysUntilDue(info.now);
    final late = !a.isDone && d != null && d < 0;
    final dueNote = a.isDone || d == null
        ? null
        : d < 0
            ? '${-d}d overdue'
            : d == 0
                ? 'Today'
                : d == 1
                    ? 'Tomorrow'
                    : null;
    final due = a.due == null
        ? const Text('—', style: TextStyle(color: TijoriTheme.muted))
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(DateFormat('d MMM yyyy').format(a.due!),
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: late ? const Color(0xFFC0392B) : TijoriTheme.ink)),
              if (dueNote != null)
                Text(dueNote,
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: late
                            ? const Color(0xFFC0392B)
                            : const Color(0xFFB0412A))),
            ],
          );

    final who = info.doer(a);
    final person = Row(
      children: [
        CircleAvatar(
          radius: 15,
          backgroundColor: const Color(0xFFE9EEFB),
          child: Text(who.isEmpty ? '?' : who[0].toUpperCase(),
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF2B4FA8))),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(who,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        ),
      ],
    );

    final priority = _Pill(
        a.priority,
        switch (a.priority) {
          'High' => (const Color(0xFFC0392B), const Color(0xFFFDECEC)),
          'Medium' => (const Color(0xFF9A6200), const Color(0xFFFFF4DF)),
          _ => (const Color(0xFF5B6B82), const Color(0xFFEEF1F6)),
        });
    final source = _Pill(
        info.source(a), (const Color(0xFF5B6B82), const Color(0xFFEEF2F8)));
    final status = info.status(a);
    final statusPill = _Pill(
        status,
        switch (status) {
          'Completed' => (const Color(0xFF2B8A3E), const Color(0xFFE7F6EC)),
          'Pending' => (const Color(0xFF5B6B82), const Color(0xFFEEF1F6)),
          _ => (const Color(0xFF2F5BC2), const Color(0xFFE9EFFE)),
        });
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Edit task',
          visualDensity: VisualDensity.compact,
          onPressed:
              _canEdit ? () => showActivityEditor(context, existing: a) : null,
          icon: const Icon(Icons.edit_note, size: 22),
        ),
        IconButton(
          tooltip: 'Delete task',
          visualDensity: VisualDensity.compact,
          onPressed: a.mine ? _delete : null,
          icon: const Icon(Icons.delete_outline, size: 21),
        ),
      ],
    );

    if (widget.table) {
      Widget cell(int i, Widget child) => Expanded(
            flex: _flex[i],
            child: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Align(alignment: Alignment.centerLeft, child: child),
            ),
          );
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          children: [
            cell(
                0,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    check,
                    const SizedBox(width: 12),
                    Expanded(child: task),
                  ],
                )),
            cell(1, card),
            cell(2, priority),
            cell(3, due),
            cell(4, person),
            cell(5, source),
            cell(6, statusPill),
            SizedBox(width: _actionsWidth, child: actions),
          ],
        ),
      );
    }

    // Phone: a compact card.
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 12, 6, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: late ? const Color(0xFFF1D3CB) : TijoriTheme.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              check,
              const SizedBox(width: 10),
              Expanded(child: task),
              actions,
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(left: 38, right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                card,
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: due),
                    Expanded(child: person),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [priority, statusPill, source],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.colors);

  final String text;
  final (Color, Color) colors;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
            color: colors.$2, borderRadius: BorderRadius.circular(20)),
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w800, color: colors.$1)),
      );
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.tint,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final Color tint;
  final String label;
  final int value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width < 600;
    return Surface(
      radius: 18,
      padding: EdgeInsets.all(small ? 14 : 20),
      onTap: onTap,
      child: Row(
        children: [
          IconTile(icon,
              size: small ? 40 : 50, bg: tint.withValues(alpha: 0.1), fg: tint),
          SizedBox(width: small ? 10 : 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: TijoriTheme.muted)),
                const SizedBox(height: 2),
                Text('$value',
                    style: const TextStyle(
                        fontSize: 28,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.ink)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? const Color(0xFF2B4FA8) : const Color(0xFF5B6B82);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: selected ? const Color(0xFFE9F0FE) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Text.rich(
              TextSpan(
                text: '$label ',
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w800, color: color),
                children: [
                  TextSpan(
                      text: '$count',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: color.withValues(alpha: 0.75))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Drop extends StatelessWidget {
  const _Drop({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String value;

  /// Value → label.
  final Map<String, String> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      // Re-created when the value changes (e.g. Reset).
      key: ValueKey(value),
      initialValue: value,
      isExpanded: true,
      decoration: const InputDecoration(isDense: true),
      items: [
        for (final e in items.entries)
          DropdownMenuItem(
            value: e.key,
            child: Text(e.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5)),
          ),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Text(text, style: const TextStyle(color: TijoriTheme.muted)),
      );
}
