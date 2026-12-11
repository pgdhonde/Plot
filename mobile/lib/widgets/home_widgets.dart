import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/record_title.dart';
import '../core/features.dart';
import '../core/connected_information_registry.dart';
import '../core/family_worlds.dart';
import '../models/activity_models.dart';
import '../models/models.dart';
import '../screens/add_record_screen.dart';
import '../screens/family_universe_screen.dart';
import '../screens/record_detail_screen.dart';
import '../screens/smart_import_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';

// Shared with the universe screen's look.
const homeSky = Color(0xFFDCE8FB);
const homeGold = Color(0xFF8A5A12);
const homeInk = Color(0xFF1B2B4B);

// =============================================================================
// Greeting
// =============================================================================

String greetingFor(DateTime now) {
  final h = now.hour;
  if (h < 5) return 'Good night';
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}

class HomeGreeting extends StatelessWidget {
  const HomeGreeting({super.key, required this.name, required this.now});

  final String name;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final first = name.trim().split(RegExp(r'\s+')).first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          DateFormat('EEEE, d MMMM').format(now).toUpperCase(),
          style: const TextStyle(
            fontSize: 11.5,
            letterSpacing: 1.4,
            color: TijoriTheme.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          first.isEmpty ? '${greetingFor(now)}!' : '${greetingFor(now)}, $first',
          style: const TextStyle(
            fontFamily: 'serif',
            fontSize: 27,
            height: 1.15,
            color: homeInk,
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// Readiness hero
// =============================================================================

class ReadinessHero extends StatelessWidget {
  const ReadinessHero({
    super.key,
    required this.score,
    required this.ready,
    required this.records,
    required this.worldsCovered,
    required this.shared,
    required this.onExplain,
  });

  final int score;
  final int ready;
  final int records;
  final int worldsCovered;
  final int shared;
  final VoidCallback onExplain;

  String get _mood => records == 0
      ? "Let's add your family's first record."
      : score >= 80
          ? 'Your family is well prepared. 🌟'
          : score >= 50
              ? 'Good progress — a few gaps to fill.'
              : 'A good start. Each detail you add helps.';

  @override
  Widget build(BuildContext context) {
    Widget stat(String value, String label) => Expanded(
          child: Column(
            children: [
              Text(value,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700)),
              Text(label,
                  style: const TextStyle(
                      color: Color(0xFFC9D8F5), fontSize: 11.5)),
            ],
          ),
        );

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: [TijoriTheme.brand, Color(0xFF2057AE)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          // Soft decorative orbit in the corner.
          Positioned(
            right: -40,
            top: -40,
            child: Container(
              width: 160,
              height: 160,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white10, width: 18),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              children: [
                Row(
                  children: [
                    _AnimatedRing(score: score),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'FAMILY READINESS',
                            style: TextStyle(
                              color: Color(0xFFC9D8F5),
                              fontSize: 11,
                              letterSpacing: 1.4,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _mood,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              height: 1.3,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$ready of $records records are well prepared',
                            style: const TextStyle(
                                color: Color(0xFFDCE7FB), fontSize: 12.5),
                          ),
                          const SizedBox(height: 2),
                          GestureDetector(
                            onTap: onExplain,
                            child: const Text(
                              'How is this worked out?',
                              style: TextStyle(
                                color: Color(0xFFFFD27A),
                                fontSize: 12.5,
                                decoration: TextDecoration.underline,
                                decorationColor: Color(0xFFFFD27A),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      stat('$records', 'records'),
                      stat('$worldsCovered / ${familyWorlds.length}',
                          'worlds started'),
                      stat('$shared', 'shared with you'),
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

class _AnimatedRing extends StatelessWidget {
  const _AnimatedRing({required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: score / 100),
      duration: const Duration(milliseconds: 1100),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => SizedBox(
        width: 92,
        height: 92,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 92,
              height: 92,
              child: CircularProgressIndicator(
                value: value,
                strokeWidth: 9,
                strokeCap: StrokeCap.round,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation(Color(0xFFFFD27A)),
              ),
            ),
            Text(
              '${(value * 100).round()}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Quick actions
// =============================================================================

class QuickAction {
  const QuickAction(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

class QuickActionsRow extends StatelessWidget {
  const QuickActionsRow({super.key, required this.actions});

  final List<QuickAction> actions;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final a in actions)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: a.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: TijoriTheme.line),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x14245BC1),
                            blurRadius: 12,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Icon(a.icon, color: TijoriTheme.accent),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      a.label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: homeInk,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// =============================================================================
// Section header
// =============================================================================

class HomeSection extends StatelessWidget {
  const HomeSection({
    super.key,
    required this.title,
    this.action,
    this.onAction,
  });

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: homeInk,
              ),
            ),
          ),
          if (action != null)
            TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}

// =============================================================================
// Coming up
// =============================================================================

/// The next few open tasks and reminders, soonest first.
class ComingUpCard extends StatelessWidget {
  const ComingUpCard({super.key, required this.onSeeAll});

  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final today = DateUtils.dateOnly(DateTime.now());
    final upcoming = [
      for (final a in state.activities)
        if (!a.isDone && a.due != null) a,
    ]..sort((a, b) => a.due!.compareTo(b.due!));

    if (upcoming.isEmpty) {
      return const Card(
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: Color(0xFFE6F4EA),
            child: Icon(Icons.event_available, color: Color(0xFF1E8E3E)),
          ),
          title: Text('Nothing due right now'),
          subtitle: Text(
            'Add a renewal or reminder from any record, and it will show '
            'up here.',
          ),
        ),
      );
    }

    String recordName(ActivityItem a) {
      final r = state.records.where((r) => r.id == a.recordId).firstOrNull;
      if (r == null) return '';
      return recordTitle(r, categoryName: state.categoryName(r.category));
    }

    return Card(
      child: Column(
        children: [
          for (final a in upcoming.take(3))
            _DueRow(
              item: a,
              recordName: recordName(a),
              daysLeft: DateUtils.dateOnly(a.due!).difference(today).inDays,
              onTap: onSeeAll,
            ),
        ],
      ),
    );
  }
}

class _DueRow extends StatelessWidget {
  const _DueRow({
    required this.item,
    required this.recordName,
    required this.daysLeft,
    required this.onTap,
  });

  final ActivityItem item;
  final String recordName;
  final int daysLeft;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final overdue = daysLeft < 0;
    final soon = daysLeft <= 7;
    final color = overdue
        ? const Color(0xFFC5221F)
        : soon
            ? const Color(0xFFB26A00)
            : TijoriTheme.accent;
    final when = overdue
        ? '${-daysLeft} ${daysLeft == -1 ? 'day' : 'days'} overdue'
        : daysLeft == 0
            ? 'Today'
            : daysLeft == 1
                ? 'Tomorrow'
                : 'In $daysLeft days';
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 48,
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(DateFormat('d').format(item.due!),
                style: TextStyle(
                    color: color, fontWeight: FontWeight.w800, fontSize: 17)),
            Text(DateFormat('MMM').format(item.due!).toUpperCase(),
                style: TextStyle(color: color, fontSize: 10)),
          ],
        ),
      ),
      title: Text(
        item.readable && item.title.isNotEmpty ? item.title : item.kind,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [if (recordName.isNotEmpty) recordName, when].join(' · '),
        style: TextStyle(color: overdue ? color : TijoriTheme.muted),
      ),
      trailing: item.priority == 'High'
          ? const Icon(Icons.priority_high, color: Color(0xFFC5221F), size: 20)
          : null,
    );
  }
}

// =============================================================================
// Worlds strip
// =============================================================================

class WorldsStrip extends StatelessWidget {
  const WorldsStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final records = [...state.records, ...state.sharedInFamily];
    return SizedBox(
      height: 150,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: familyWorlds.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final w = familyWorlds[i];
          final ids = w.categoryIds.toSet();
          final count = records.where((r) => ids.contains(r.category)).length;
          final started = {
            for (final r in records)
              if (ids.contains(r.category)) r.category,
          }.length;
          final progress = math.min(1.0, started / w.categories.length);
          return InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => FamilyUniverseScreen(initialWorld: w),
            )),
            child: Container(
              width: 140,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  colors: [homeSky, Color.lerp(homeSky, w.color, 0.25)!],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                border: Border.all(color: Colors.white),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(w.icon, color: homeGold, size: 22),
                  ),
                  const Spacer(),
                  Text(
                    w.name,
                    maxLines: 2,
                    style: const TextStyle(
                      fontFamily: 'serif',
                      fontSize: 14.5,
                      height: 1.15,
                      color: homeInk,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    count == 0 ? 'Not started' : '$count records',
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF2E4A78)),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 4,
                      color: homeGold,
                      backgroundColor: Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// =============================================================================
// Recently added
// =============================================================================

class RecentRecordsStrip extends StatelessWidget {
  const RecentRecordsStrip({super.key, required this.scores});

  /// Readiness score by record id.
  final Map<String, int> scores;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    // The server lists records oldest first.
    final recent = state.records.reversed.take(8).toList();
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: recent.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final r = recent[i];
          final category =
              state.categories.where((c) => c.id == r.category).firstOrNull;
          final score = scores[r.id] ?? 0;
          return InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => RecordDetailScreen(record: r),
            )),
            child: Container(
              width: 160,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: TijoriTheme.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        ConnectedInformationRegistry.iconForCategory(
                            category?.icon ?? ''),
                        color: TijoriTheme.accent,
                        size: 22,
                      ),
                      const Spacer(),
                      if (readinessEnabled) _ScoreDot(score: score),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    recordTitle(r, categoryName: state.categoryName(r.category)),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, color: homeInk),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    // The kind first: "Farm land · Properties".
                    [
                      if (r.subtype.isNotEmpty) r.subtype,
                      state.categoryName(r.category),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5, color: TijoriTheme.muted),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ScoreDot extends StatelessWidget {
  const _ScoreDot({required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    final color = score >= 80
        ? const Color(0xFF1E8E3E)
        : score >= 50
            ? const Color(0xFFB26A00)
            : const Color(0xFFC5221F);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text('$score%',
          style: TextStyle(
              color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

// =============================================================================
// Tip of the day
// =============================================================================

const _tips = [
  (Icons.person_add_alt_outlined, 'Check your nominees',
      'A policy or account without a current nominee is slow to claim. '
          'Add the nominee to each record.'),
  (Icons.place_outlined, 'Note where the originals are',
      'Knowing a deed exists is half the job — say which drawer or locker '
          'the original is in.'),
  (Icons.event_repeat, 'Set renewal reminders',
      'Add renewal dates to insurance and vehicles; Tijori reminds you a '
          'day before.'),
  (Icons.groups_outlined, "Include your parents' things",
      "Their health cover and bank accounts matter in an emergency — add "
          "them with 'Whose is it?'."),
  (Icons.document_scanner_outlined, 'Scan instead of typing',
      'Scan a property tax bill or utility bill and Tijori fills in the '
          'details on this phone.'),
  (Icons.link, 'Connect related records',
      "Link a home to its insurance, loan and bills so your family sees the "
          "whole picture."),
  (Icons.lock_outline, 'Only you hold the keys',
      'Details are encrypted on your phone. Even Tijori cannot read them — '
          'share only what someone needs.'),
];

class TipCard extends StatelessWidget {
  const TipCard({super.key, required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final dayOfYear = now.difference(DateTime(now.year)).inDays;
    final (icon, title, text) = _tips[dayOfYear % _tips.length];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7E6),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF3DFB5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFFCE9C4),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: homeGold),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'TIP OF THE DAY',
                  style: TextStyle(
                    fontSize: 10.5,
                    letterSpacing: 1.3,
                    color: homeGold,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, color: homeInk)),
                const SizedBox(height: 3),
                Text(text,
                    style: const TextStyle(
                        color: Color(0xFF5B5140), fontSize: 13, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// "Add a record" picker
// =============================================================================

/// Lets the user pick what to add, grouped by world.
Future<void> showAddRecordPicker(BuildContext context) async {
  final state = context.read<AppState>();
  final category = await showModalBottomSheet<Category>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            const Text(
              'What would you like to add?',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            const Text(
              'A name and a number is enough — add more later.',
              style: TextStyle(color: TijoriTheme.muted),
            ),
            const SizedBox(height: 12),
            Card(
              color: const Color(0xFFEEF4FD),
              child: ListTile(
                leading: const Icon(Icons.document_scanner_outlined,
                    color: TijoriTheme.accent),
                title: const Text('Have the document? Scan it'),
                subtitle: const Text('Tijori works out what it is and fills '
                    'it in — on this phone.'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const SmartImportScreen(),
                  ));
                },
              ),
            ),
            for (final w in familyWorlds) ...[
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 8),
                child: Row(
                  children: [
                    Icon(w.icon, size: 18, color: homeGold),
                    const SizedBox(width: 6),
                    Text(w.name,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final wc in w.categories)
                    if (state.visibleCategories
                            .where((c) => c.id == wc.categoryId)
                            .firstOrNull
                        case final c?)
                      ActionChip(
                        avatar: Icon(
                          ConnectedInformationRegistry.iconForCategory(c.icon),
                          size: 18,
                          color: TijoriTheme.accent,
                        ),
                        label: Text(wc.label),
                        onPressed: () => Navigator.pop(ctx, c),
                      ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );
  if (category == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => AddRecordScreen(category: category),
  ));
}
