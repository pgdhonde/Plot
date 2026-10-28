import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../models/activity_models.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/home_widgets.dart' show greetingFor;
import '../widgets/tijori_ui.dart';
import '../widgets/workflow_widgets.dart';
import 'record_detail_screen.dart';

/// Family To-Do: every task and reminder across the family's records, in
/// one calm place. "Today" picks a few things worth doing; "All tasks" is the
/// full library by category.
class TodoScreen extends StatefulWidget {
  const TodoScreen({super.key, this.onOpenRecords});

  /// Switches to Kya Hai (the records tab).
  final VoidCallback? onOpenRecords;

  @override
  State<TodoScreen> createState() => _TodoScreenState();
}


class _TodoScreenState extends State<TodoScreen> {
  int _section = 0;
  String _status = 'open';
  String _category = 'all';
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _filter(String status) => setState(() {
        _status = status;
        _category = 'all';
        _query = '';
        _search.clear();
        _section = 1;
      });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final now = DateTime.now();
    final items = state.activities;
    final open = items.where((a) => !a.isDone).toList();
    final done = items.length - open.length;
    final view = _TaskView(state, now);

    return RefreshIndicator(
      onRefresh: () => state.loadActivities(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Overline(
                  'Your family, moving forward  /  '
                  '${DateFormat('EEEE, d MMMM').format(now)}',
                  live: true,
                ),
                const SizedBox(height: 8),
                AccentHeadline(
                  _section == 0 ? '${greetingFor(now)}.' : 'Family To-Do.',
                  _section == 0 ? 'Make room for life.' : '',
                ),
                const SizedBox(height: 6),
                const Text(
                  'The little things that keep a family ready, cared for and '
                  'moving forward.',
                  style: TextStyle(color: TijoriTheme.muted, fontSize: 13.5),
                ),
                const SizedBox(height: 14),
                // Full width on phones; a compact button on wide screens.
                Row(
                  children: [
                    if (MediaQuery.sizeOf(context).width >= 760)
                      const Spacer(),
                    Expanded(
                      flex: MediaQuery.sizeOf(context).width >= 760 ? 0 : 1,
                      child: FilledButton.icon(
                        onPressed: state.records.isEmpty
                            ? null
                            : () => showActivityEditor(context),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('New task'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                JourneyBar(
                  current: 1,
                  onRecords: widget.onOpenRecords ?? () {},
                  onTodo: () => setState(() => _section = 0),
                ),
                const SizedBox(height: 16),
                PillTabs(
                  tabs: const [
                    PillTab(Icons.auto_awesome_outlined, 'Today'),
                    PillTab(Icons.layers_outlined, 'All tasks'),
                    PillTab(Icons.groups_outlined, 'My family'),
                    PillTab(Icons.show_chart, 'Updates'),
                  ],
                  selected: _section,
                  onSelect: (i) => setState(() => _section = i),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(40),
                      border: Border.all(color: const Color(0xFFE8EBF1)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const LiveDot(),
                        const SizedBox(width: 9),
                        Text('${items.length} connected tasks · $done done',
                            style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF66748A))),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                if (state.records.isEmpty)
                  const _EmptyNote(
                    'Add a record first in Kya Hai — a home, a policy, an '
                    'account — then add what needs doing for it here.',
                  )
                else
                  switch (_section) {
                    0 => _today(view, open),
                    1 => _all(view),
                    2 => _family(view),
                    _ => _updates(view),
                  },
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Today
  // ---------------------------------------------------------------------------

  Widget _today(_TaskView view, List<ActivityItem> open) {
    final focus = view.focus(3);
    final first = focus.isEmpty ? null : focus.first;
    final rest = [
      ...focus.skip(1),
      ...view.ranked(open).where((a) => !focus.contains(a)),
    ].take(3).toList();
    final linked = open.where((a) => a.pendingReviews.isNotEmpty).length;
    final approvals = [...open, ...view.state.assignedToMe]
        .where((a) => a.workflowStage == 'review')
        .length;
    final waiting = [...open, ...view.state.assignedToMe]
        .where((a) => a.workflowStage == 'waiting')
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TwoUp(
          left: _NextBestMove(item: first, view: view, onAll: () => _filter('open')),
          right: _BigPicture(
            view: view,
            onActivity: () => setState(() => _section = 3),
          ),
          leftFlex: 155,
          rightFlex: 77,
        ),
        const SizedBox(height: 28),
        const Overline('Tijori is looking out for you'),
        const SizedBox(height: 5),
        const Text('What needs a little attention?',
            style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.7,
                color: TijoriTheme.ink)),
        const SizedBox(height: 13),
        ResponsiveGrid(
          minItemWidth: 280,
          children: [
            AttentionTile(
              icon: Icons.link,
              tone: AttentionTone.coral,
              title: '$linked linked checks',
              subtitle: 'Review the other categories a step depends on',
              onTap: () => _filter('blocked'),
            ),
            AttentionTile(
              icon: Icons.shield_outlined,
              tone: AttentionTone.lilac,
              title: '$approvals family approvals',
              subtitle: 'Review the evidence before closing',
              onTap: () => _filter('review'),
            ),
            AttentionTile(
              icon: Icons.schedule,
              tone: AttentionTone.blue,
              title: '$waiting waiting on help',
              subtitle: 'Know who can unblock progress',
              onTap: () => _filter('waiting'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        _TwoUp(
          leftFlex: 131,
          rightFlex: 75,
          left: Surface(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionHead(
                  overline: 'Keep things moving',
                  title: 'Your next moves',
                  count: open.length,
                  subtitle: 'One clear next action, never an overwhelming '
                      'board.',
                  action: 'All tasks',
                  onAction: () => _filter('open'),
                ),
                if (rest.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Nothing else open. Your family can take a moment to '
                      'celebrate.',
                      style: TextStyle(color: TijoriTheme.muted),
                    ),
                  )
                else
                  for (var i = 0; i < rest.length; i++) ...[
                    if (i > 0) const Divider(),
                    _TaskRow(item: rest[i], view: view),
                  ],
              ],
            ),
          ),
          right: _CheckIn(view: view),
        ),
        const SizedBox(height: 28),
        SectionHead(
          overline: 'Every corner of family life',
          title: 'Explore by category',
          subtitle: 'Every task is linked to its record in Kya Hai.',
          action: 'All',
          onAction: () => _filter('all'),
        ),
        _CategoryStrip(
          view: view,
          onTasks: (id) => setState(() {
            _status = 'all';
            _category = id;
            _section = 1;
          }),
        ),
        const SizedBox(height: 28),
        _TwoUp(
          left: _FamilyCircle(view: view, onOpen: () => setState(() => _section = 2)),
          right: _Moments(view: view, onOpen: () => setState(() => _section = 3)),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // All tasks
  // ---------------------------------------------------------------------------

  Widget _all(_TaskView view) {
    final all = [...view.state.activities, ...view.state.assignedToMe];
    final q = _query.trim().toLowerCase();
    bool matches(ActivityItem a) {
      final days = view.days(a);
      final ok = switch (_status) {
        'open' => !a.isDone,
        'overdue' => !a.isDone && days < 0,
        'high' => !a.isDone && a.priority == 'High',
        'nodate' => !a.isDone && a.due == null,
        'review' => a.workflowStage == 'review',
        'waiting' => a.workflowStage == 'waiting',
        'blocked' => !a.isDone && a.pendingReviews.isNotEmpty,
        'mine' => !a.mine && !a.isDone,
        'done' => a.isDone,
        _ => true,
      };
      if (!ok) return false;
      if (_category != 'all' && view.categoryOf(a) != _category) return false;
      if (q.isEmpty) return true;
      return '${a.title} ${a.kind} ${view.recordName(a)} '
              '${view.categoryName(a)} ${a.assigneeName} ${a.ownerName}'
          .toLowerCase()
          .contains(q);
    }

    final filtered = view.ranked(all.where(matches).toList());
    final groups = <String, List<ActivityItem>>{};
    for (final a in filtered) {
      groups.putIfAbsent(view.categoryOf(a), () => []).add(a);
    }
    int count(bool Function(ActivityItem) f) => all.where(f).length;

    final categoriesWithTasks = {
      for (final a in all) view.categoryOf(a),
    }..remove('');

    return Surface(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHead(
            overline: 'Every task, one connected place',
            title: _category == 'all'
                ? 'Family task library'
                : '${view.state.categoryName(_category)} tasks',
            subtitle: '${filtered.length} visible of ${all.length} tasks.',
            action: 'Clear',
            onAction: () => setState(() {
              _status = 'all';
              _category = 'all';
              _query = '';
              _search.clear();
            }),
          ),
          TextField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search task, record or category…',
              fillColor: Color(0xFFF7F9FD),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _category,
            isExpanded: true,
            decoration: const InputDecoration(isDense: true),
            items: [
              const DropdownMenuItem(
                  value: 'all', child: Text('All categories')),
              for (final id in categoriesWithTasks)
                DropdownMenuItem(
                    value: id, child: Text(view.state.categoryName(id))),
            ],
            onChanged: (v) => setState(() => _category = v ?? 'all'),
          ),
          const SizedBox(height: 14),
          CountChips(
            items: [
              ('all', 'All', all.length),
              ('open', 'To do', count((a) => !a.isDone)),
              ('overdue', 'Overdue',
                  count((a) => !a.isDone && view.days(a) < 0)),
              ('review', 'For approval',
                  count((a) => a.workflowStage == 'review')),
              ('waiting', 'Waiting',
                  count((a) => a.workflowStage == 'waiting')),
              ('blocked', 'Linked checks',
                  count((a) => !a.isDone && a.pendingReviews.isNotEmpty)),
              if (view.state.assignedToMe.isNotEmpty)
                ('mine', 'Assigned to me', count((a) => !a.mine && !a.isDone)),
              ('high', 'High priority',
                  count((a) => !a.isDone && a.priority == 'High')),
              ('nodate', 'No date',
                  count((a) => !a.isDone && a.due == null)),
              ('done', 'Completed', count((a) => a.isDone)),
            ],
            selected: _status,
            onSelect: (s) => setState(() => _status = s),
          ),
          const SizedBox(height: 14),
          if (groups.isEmpty)
            const _EmptyNote('Nothing here. Try another filter.')
          else
            for (final e in groups.entries)
              _CategoryGroup(
                categoryId: e.key,
                items: e.value,
                view: view,
                initiallyOpen: filtered.length <= 12 || _category != 'all' ||
                    q.isNotEmpty || e.key == groups.keys.first,
              ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // My family
  // ---------------------------------------------------------------------------

  Widget _family(_TaskView view) {
    final state = view.state;
    // My tasks, grouped by who is responsible for them.
    final byPerson = <String, List<ActivityItem>>{};
    for (final a in state.activities) {
      final who = a.assigneeName.isEmpty
          ? (state.displayName.isEmpty ? 'You' : state.displayName)
          : a.assigneeName;
      byPerson.putIfAbsent(who, () => []).add(a);
    }
    final assigned = state.assignedToMe;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHead(
          overline: 'Work by family member',
          title: 'Shared work, clearly owned.',
          subtitle: 'Who is accountable for what. Assign a task from its '
              'People tab.',
        ),
        ResponsiveGrid(
          minItemWidth: 260,
          children: [
            for (final (i, e) in byPerson.entries.indexed)
              _PersonCard(
                name: e.key,
                tone: i,
                line: '${e.value.where((a) => !a.isDone).length} ongoing · '
                    '${e.value.where((a) => a.isDone).length} completed',
                progress: e.value.where((a) => a.isDone).length /
                    e.value.length,
                action: 'View work',
                onTap: () => setState(() {
                  _status = 'open';
                  _query = e.key == state.displayName ? '' : e.key;
                  _search.text = _query;
                  _category = 'all';
                  _section = 1;
                }),
              ),
            if (byPerson.isEmpty)
              _PersonCard(
                name: state.displayName.isEmpty ? 'You' : state.displayName,
                tone: 0,
                line: 'No tasks yet',
              ),
          ],
        ),
        const SizedBox(height: 22),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHead(
                overline: 'From other families',
                title: 'Assigned to me',
                count: assigned.where((a) => !a.isDone).length,
                subtitle: 'Tasks others asked you to do. You see the task '
                    'only, not their records.',
              ),
              if (assigned.isEmpty)
                const Text('Nothing assigned to you right now.',
                    style: TextStyle(color: TijoriTheme.muted))
              else
                for (var i = 0; i < assigned.length; i++) ...[
                  if (i > 0) const Divider(),
                  _TaskRow(item: assigned[i], view: view),
                ],
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Updates
  // ---------------------------------------------------------------------------

  Widget _updates(_TaskView view) {
    final finished =
        view.state.activities.where((a) => a.isDone).toList().reversed.toList();
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHead(
            overline: 'Real progress, not points',
            title: 'Every small step has a story.',
            subtitle: 'Tasks your family has completed.',
          ),
          if (finished.isEmpty)
            const _EmptyNote(
                'When a task is completed, it appears here as part of your '
                "family's progress.")
          else
            for (final a in finished.take(60))
              _UpdateRow(item: a, view: view),
        ],
      ),
    );
  }
}

// =============================================================================
// Shared view helpers
// =============================================================================

class _TaskView {
  _TaskView(this.state, this.now)
      : _records = {for (final r in state.records) r.id: r};

  final AppState state;
  final DateTime now;
  final Map<String, Record> _records;

  Record? recordOf(ActivityItem a) => _records[a.recordId];

  String recordName(ActivityItem a) {
    final r = recordOf(a);
    if (r == null) {
      // Assigned to me on someone else's record.
      if (a.recordTitle.isNotEmpty) return a.recordTitle;
      return a.recordCategory.isEmpty
          ? 'Family task'
          : state.categoryName(a.recordCategory);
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

  IconData iconFor(String categoryId) {
    final c = state.categories.where((c) => c.id == categoryId).firstOrNull;
    return ConnectedInformationRegistry.iconForCategory(c?.icon ?? '');
  }

  /// Days to the due date; undated counts as far away.
  int days(ActivityItem a) => a.daysUntilDue(now) ?? 999;

  /// How much a task deserves attention today.
  int score(ActivityItem a) {
    if (a.isDone) return -1000;
    final d = days(a);
    var n = 0;
    if (d < 0) {
      n += 42;
    } else if (d == 0) {
      n += 35;
    } else if (d <= 7) {
      n += 24;
    } else if (d <= 21) {
      n += 10;
    }
    if (a.priority == 'High') n += 22;
    if (a.kind == 'Alert' || a.kind == 'Risk') n += 5;
    // Waiting for my approval, or asked of me by someone else.
    if (a.mine && a.workflowStage == 'review') n += 26;
    if (!a.mine) n += 8;
    if (a.workflowStage == 'waiting') n += 7;
    if (a.pendingReviews.isNotEmpty) n += 5;
    return n;
  }

  List<ActivityItem> ranked(List<ActivityItem> items) => [...items]
    ..sort((a, b) {
      final s = score(b).compareTo(score(a));
      if (s != 0) return s;
      return days(a).compareTo(days(b));
    });

  /// Up to [n] open tasks worth doing today, from different categories
  /// where possible.
  List<ActivityItem> focus(int n) {
    final ranked = this.ranked([
      for (final a in [...state.activities, ...state.assignedToMe])
        if (!a.isDone) a,
    ]);
    final picked = <ActivityItem>[];
    final seen = <String>{};
    for (final a in ranked) {
      if (picked.length >= n) break;
      if (seen.add(categoryOf(a))) picked.add(a);
    }
    for (final a in ranked) {
      if (picked.length >= n) break;
      if (!picked.contains(a)) picked.add(a);
    }
    return picked;
  }

  String when(ActivityItem a) {
    final d = a.daysUntilDue(now);
    if (d == null) return 'No date';
    if (d < -1) return '${-d} days overdue';
    if (d == -1) return '1 day overdue';
    if (d == 0) return 'Due today';
    if (d == 1) return 'Tomorrow';
    if (d <= 7) return 'In $d days';
    return DateFormat('d MMM').format(a.due!);
  }

  (String, PillTone) status(ActivityItem a) {
    final stage = a.workflowStage;
    if (a.isDone) return ('Completed', PillTone.done);
    if (stage == 'review') {
      return (a.mine ? 'Needs approval' : 'With owner', PillTone.review);
    }
    if (stage == 'waiting') return ('Waiting', PillTone.blocked);
    if (a.pendingReviews.isNotEmpty) return ('Linked checks', PillTone.blocked);
    if (days(a) < 0) return ('Overdue', PillTone.blocked);
    if (stage != 'planned') return (stageLabel(stage), PillTone.accent);
    if (a.priority == 'High') return ('High priority', PillTone.review);
    if (a.kind != 'Task') return (a.kind, PillTone.accent);
    return ('To do', PillTone.neutral);
  }

  void openRecord(BuildContext context, ActivityItem a) {
    final r = recordOf(a);
    if (r == null) return;
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => RecordDetailScreen(record: r)));
  }
}

/// Side by side when wide, stacked when narrow.
class _TwoUp extends StatelessWidget {
  const _TwoUp({
    required this.left,
    required this.right,
    this.leftFlex = 1,
    this.rightFlex = 1,
  });

  final Widget left;
  final Widget right;
  final int leftFlex;
  final int rightFlex;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < 760) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, const SizedBox(height: 15), right],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: leftFlex, child: left),
            const SizedBox(width: 15),
            Expanded(flex: rightFlex, child: right),
          ],
        ),
      );
    });
  }
}

// =============================================================================
// Today pieces
// =============================================================================

class _NextBestMove extends StatelessWidget {
  const _NextBestMove({required this.item, required this.view, required this.onAll});

  final ActivityItem? item;
  final _TaskView view;
  final VoidCallback onAll;

  @override
  Widget build(BuildContext context) {
    final a = item;
    return Spotlight(
      minHeight: 330,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Flexible(
                child: GlassPill('YOUR NEXT BEST MOVE',
                    icon: Icons.auto_awesome_outlined),
              ),
              Spacer(),
              Text('Personal focus',
                  style: TextStyle(fontSize: 10.5, color: Color(0xFFB8C7F2))),
            ],
          ),
          const SizedBox(height: 34),
          if (a == null) ...[
            const Text('Everything is up to date.',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 27,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1)),
            const SizedBox(height: 8),
            const Text(
              'Add a renewal or a task from any record when something needs '
              'attention.',
              style: TextStyle(color: Color(0xFFD2DBF5)),
            ),
          ] else ...[
            Text(
              '${view.categoryName(a)}  /  ${view.recordName(a)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Color(0xFFAFC4F9),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Text(
              a.readable && a.title.isNotEmpty ? a.title : a.kind,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 27,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: -1,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                GlassPill(view.when(a), icon: Icons.schedule),
                GlassPill(a.kind, icon: Icons.label_outline),
                if (a.priority == 'High')
                  const GlassPill('High priority', icon: Icons.flag_outlined),
              ],
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 9,
              runSpacing: 9,
              children: [
                SpotlightButton(
                  'Continue this task',
                  primary: true,
                  onTap: a.readable
                      ? () => showTaskWorkflow(context, a)
                      : null,
                ),
                SpotlightButton(
                  'Open the record',
                  onTap: () => view.openRecord(context, a),
                ),
              ],
            ),
          ],
          const SizedBox(height: 22),
          Container(height: 1, color: Colors.white.withValues(alpha: 0.12)),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                    color: Color(0xFFE8DABD), shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              const Expanded(
                child: Text('ONE GOOD STEP IS ENOUGH',
                    style: TextStyle(
                        color: Color(0xFFBFC9E6),
                        fontSize: 10,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w700)),
              ),
              TextButton.icon(
                onPressed: onAll,
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                icon: const Text('See all tasks',
                    style: TextStyle(fontSize: 11.5)),
                label: const Icon(Icons.arrow_forward, size: 14),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BigPicture extends StatelessWidget {
  const _BigPicture({required this.view, required this.onActivity});

  final _TaskView view;
  final VoidCallback onActivity;

  @override
  Widget build(BuildContext context) {
    final all = view.state.activities;
    final done = all.where((a) => a.isDone).length;
    final open = all.length - done;
    final high = all.where((a) => !a.isDone && a.priority == 'High').length;
    final pct = all.isEmpty ? 0 : (done * 100 / all.length).round();
    Widget stat(int n, String label) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Text('$n',
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w800)),
              ),
              Flexible(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF95A0B1))),
              ),
            ],
          ),
        );
    return Surface(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Expanded(child: Overline('The big picture')),
              CircleAvatar(
                radius: 18,
                backgroundColor: TijoriTheme.softAccent,
                child: Icon(Icons.show_chart, size: 19, color: Color(0xFF6271D2)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('Every step adds up.',
              style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7)),
          const SizedBox(height: 4),
          const Text('Family work, connected to the right records.',
              style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted)),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ProgressRing(
                  value: pct / 100, label: '$pct%', caption: 'completed',
                  size: 120),
              const SizedBox(width: 14),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    stat(open, 'To do'),
                    stat(done, 'Done'),
                    stat(high, 'High priority'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(),
          Row(
            children: [
              const Icon(Icons.check, size: 16, color: Color(0xFF6E8C7A)),
              const SizedBox(width: 6),
              Expanded(
                child: Text('$done completed so far',
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF808A9A))),
              ),
              TextButton(
                onPressed: onActivity,
                child: const Text('View updates',
                    style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One useful question a day; "Need to check" becomes a dated task.
class _CheckIn extends StatefulWidget {
  const _CheckIn({required this.view});

  final _TaskView view;

  @override
  State<_CheckIn> createState() => _CheckInState();
}

const _questions = {
  'property': 'Could someone in your family find the original ownership '
      'papers without calling you?',
  'insurance': 'Does someone else know whom to call, and which papers are '
      'needed, to claim this policy?',
  'bank': 'Would the right person know the branch, nominee and safe '
      'process if you were unavailable?',
  'investments': 'Has your family agreed who should look after these '
      'investments in an emergency?',
  'loans': 'Does another family member know where to find the loan and its '
      'repayments?',
  'wills': 'Can your family find the latest signed will, and who to call?',
  'vehicles': 'Does someone else know where the RC and insurance papers are '
      'kept?',
};

class _CheckInState extends State<_CheckIn> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final state = view.state;
    final now = view.now;
    final withQuestions = [
      for (final r in state.records)
        if (_questions.containsKey(r.category)) r,
    ];
    final record = withQuestions.isEmpty
        ? (state.records.isEmpty ? null : state.records.first)
        : withQuestions[now.difference(DateTime(now.year)).inDays %
            withQuestions.length];
    final name = record == null
        ? 'your family records'
        : record.title.isNotEmpty
            ? record.title
            : state.categoryName(record.category);
    final question = _questions[record?.category] ??
        'Could someone else safely find the documents and next steps for '
            '$name?';
    final answer = state.checkins[DateFormat('yyyy-MM-dd').format(now)];

    Future<void> respond(String value) async {
      setState(() => _busy = true);
      try {
        await state.answerCheckin(
          answer: value,
          categoryId: record?.category ?? '',
          recordId: record?.id,
          question: question,
        );
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Could not save the answer. Try again.')));
        }
      }
      if (mounted) setState(() => _busy = false);
    }

    return Surface(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFF2F1FF), Color(0xFFFFF9F5)],
      ),
      borderColor: const Color(0xFFEAE7F5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Overline('The one-minute family check-in'),
          const SizedBox(height: 18),
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: const Color(0xFFE5DEED)),
            ),
            child: const Icon(Icons.help_outline,
                color: Color(0xFF6472D5), size: 28),
          ),
          const SizedBox(height: 16),
          const AccentHeadline('One question.', 'A more prepared family.',
              size: 22, accentColor: Color(0xFF7775A6)),
          const SizedBox(height: 12),
          Text(question,
              style: const TextStyle(
                  color: Color(0xFF454963),
                  fontSize: 14,
                  height: 1.55,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          if (answer != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF7EF),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(
                answer == 'covered'
                    ? "✓ Today's answer: we're covered"
                    : "✓ Follow-up added to this week's tasks",
                style: const TextStyle(
                    color: Color(0xFF4A8763),
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5),
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => respond('covered'),
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text("We're covered"),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 44)),
                  onPressed:
                      _busy || record == null ? null : () => respond('check'),
                  icon: const Icon(Icons.arrow_forward, size: 16),
                  label: const Text('Create a follow-up'),
                ),
              ],
            ),
          const SizedBox(height: 18),
          Text('About $name · saved for your family',
              style: const TextStyle(fontSize: 10.5, color: Color(0xFF9A9BB0))),
        ],
      ),
    );
  }
}

class _CategoryStrip extends StatelessWidget {
  const _CategoryStrip({required this.view, required this.onTasks});

  final _TaskView view;
  final ValueChanged<String> onTasks;

  @override
  Widget build(BuildContext context) {
    final byCat = <String, List<ActivityItem>>{};
    for (final a in view.state.activities) {
      final c = view.recordOf(a)?.category;
      if (c != null) byCat.putIfAbsent(c, () => []).add(a);
    }
    final ranked = byCat.entries.toList()
      ..sort((a, b) => b.value.where((x) => !x.isDone).length.compareTo(
          a.value.where((x) => !x.isDone).length));
    if (ranked.isEmpty) {
      return const _EmptyNote(
          'Tasks you add to records will be grouped by category here.');
    }
    return ResponsiveGrid(
      minItemWidth: 210,
      children: [
        for (final e in ranked.take(8))
          Surface(
            radius: 18,
            padding: const EdgeInsets.all(16),
            onTap: () => onTasks(e.key),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconTile(view.iconFor(e.key),
                        size: 44, bg: const Color(0xFFF1F3FD)),
                    const Spacer(),
                    const Icon(Icons.north_east,
                        size: 16, color: Color(0xFF8994A7)),
                  ],
                ),
                const SizedBox(height: 14),
                Text(view.state.categoryName(e.key),
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  '${e.value.where((a) => !a.isDone).length} to do · '
                  '${e.value.where((a) => a.isDone).length} done',
                  style:
                      const TextStyle(fontSize: 11.5, color: Color(0xFF939CAD)),
                ),
                const SizedBox(height: 12),
                ProgressTrack(
                  value: e.value.where((a) => a.isDone).length /
                      e.value.length,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _FamilyCircle extends StatelessWidget {
  const _FamilyCircle({required this.view, required this.onOpen});

  final _TaskView view;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final state = view.state;
    final names = <String>[
      state.displayName.isEmpty ? 'You' : state.displayName,
      for (final c in state.contacts)
        if (c.relation == 'family') c.name.isEmpty ? c.email : c.name,
    ].take(4).toList();
    final open = state.activities.where((a) => !a.isDone).length;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHead(
            overline: 'Your family circle',
            title: 'Better together.',
            action: 'People',
            onAction: onOpen,
          ),
          for (final (i, n) in names.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFBFCFE),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: const Color(0xFFEFF0F6)),
                ),
                child: Row(
                  children: [
                    InitialAvatar(n, tone: i),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(n,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 13)),
                          Text(
                            i == 0
                                ? '$open open responsibilities'
                                : 'Family member',
                            style: const TextStyle(
                                fontSize: 11, color: Color(0xFF99A1B0)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Moments extends StatelessWidget {
  const _Moments({required this.view, required this.onOpen});

  final _TaskView view;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final finished = view.state.activities
        .where((a) => a.isDone)
        .toList()
        .reversed
        .take(3)
        .toList();
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHead(
            overline: 'Real progress, not points',
            title: 'Family moments of progress',
            action: 'Updates',
            onAction: onOpen,
          ),
          if (finished.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                "Your family's completed steps will appear here once work "
                'begins.',
                style: TextStyle(color: Color(0xFF919BAC), fontSize: 12.5),
              ),
            )
          else
            for (final a in finished) _UpdateRow(item: a, view: view),
        ],
      ),
    );
  }
}

// =============================================================================
// Rows
// =============================================================================

/// A task row in the V18 style: icon tile, title, record, status, date and
/// quick links.
class _TaskRow extends StatefulWidget {
  const _TaskRow({required this.item, required this.view});

  final ActivityItem item;
  final _TaskView view;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> {
  bool _busy = false;

  Future<void> _toggle() async {
    setState(() => _busy = true);
    try {
      await context.read<AppState>().updateActivity(
            widget.item,
            status: widget.item.isDone ? 'Open' : 'Done',
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.item;
    final view = widget.view;
    final (label, tone) = view.status(a);
    final late = !a.isDone && view.days(a) < 0;
    final category = view.recordOf(a)?.category ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: a.readable
                ? () => showTaskWorkflow(context, a)
                : null,
            child: Row(
              children: [
                IconTile(view.iconFor(category)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a.readable && a.title.isNotEmpty ? a.title : a.kind,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          height: 1.35,
                          color: a.isDone
                              ? const Color(0xFF8F9AAB)
                              : const Color(0xFF29354B),
                          decoration:
                              a.isDone ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${view.recordName(a)} · ${view.categoryName(a)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11.5, color: Color(0xFF9A9FAC)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(label, tone: tone),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 55, top: 6),
            child: Wrap(
              spacing: 14,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.schedule,
                        size: 13,
                        color: late
                            ? const Color(0xFFBC7258)
                            : const Color(0xFF929AAA)),
                    const SizedBox(width: 4),
                    Text(view.when(a),
                        style: TextStyle(
                            fontSize: 11,
                            color: late
                                ? const Color(0xFFBC7258)
                                : const Color(0xFF929AAA))),
                  ],
                ),
                _Link('Record', () => view.openRecord(context, a)),
                if (a.readable && a.mine)
                  _busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : _Link(a.isDone ? 'Reopen' : 'Mark done', _toggle),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF586BB9))),
            const SizedBox(width: 2),
            const Icon(Icons.north_east, size: 11, color: Color(0xFF586BB9)),
          ],
        ),
      ),
    );
  }
}

class _CategoryGroup extends StatelessWidget {
  const _CategoryGroup({
    required this.categoryId,
    required this.items,
    required this.view,
    required this.initiallyOpen,
  });

  final String categoryId;
  final List<ActivityItem> items;
  final _TaskView view;
  final bool initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final open = items.where((a) => !a.isDone).length;
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8EBF2)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey('todo-group-$categoryId'),
          initiallyExpanded: initiallyOpen,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
          leading: IconTile(view.iconFor(categoryId),
              size: 40, bg: const Color(0xFFF0F3FC)),
          title: Text(
            categoryId.isEmpty
                ? 'Other'
                : view.state.categoryName(categoryId),
            style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF31415C)),
          ),
          subtitle: Text('${items.length} matching · $open open',
              style: const TextStyle(fontSize: 11, color: Color(0xFF9AA4B2))),
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const Divider(),
              _TaskRow(item: items[i], view: view),
            ],
          ],
        ),
      ),
    );
  }
}

class _UpdateRow extends StatelessWidget {
  const _UpdateRow({required this.item, required this.view});

  final ActivityItem item;
  final _TaskView view;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: item.readable
          ? () => showTaskWorkflow(context, item)
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 17,
              backgroundColor: Color(0xFFEAF5ED),
              child: Icon(Icons.check, size: 17, color: Color(0xFF578365)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.readable && item.title.isNotEmpty
                        ? item.title
                        : item.kind,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF30405A)),
                  ),
                  Text('Completed · ${view.recordName(item)}',
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF9AA4B4))),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward, size: 16, color: Color(0xFF8793AB)),
          ],
        ),
      ),
    );
  }
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({
    required this.name,
    required this.tone,
    required this.line,
    this.progress,
    this.action,
    this.onTap,
  });

  final String name;
  final int tone;
  final String line;
  final double? progress;
  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Surface(
      radius: 18,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InitialAvatar(name, tone: tone, size: 52),
          const SizedBox(height: 14),
          Text(name,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 3),
          Text(line,
              style: const TextStyle(fontSize: 12, color: TijoriTheme.muted)),
          if (progress != null) ...[
            const SizedBox(height: 12),
            ProgressTrack(value: progress!),
          ],
          if (action != null) ...[
            const SizedBox(height: 12),
            ArrowButton(action!, onTap: onTap),
          ],
        ],
      ),
    );
  }
}

class _EmptyNote extends StatelessWidget {
  const _EmptyNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFDBE2F0)),
        color: Colors.white,
      ),
      child: Text(text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFF97A2B0))),
    );
  }
}
