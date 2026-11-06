import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/connected_information_registry.dart';
import '../core/readiness.dart';
import '../core/readiness_pillars.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/tijori_ui.dart';
import 'lock_screen.dart';
import 'people_screen.dart';
import 'record_detail_screen.dart';

/// Family Readiness: are the things you have built discoverable, provable,
/// protected and actionable? Scores come only from what the family has
/// actually filled in and connected — never from guesses.
class ReadinessScreen extends StatefulWidget {
  const ReadinessScreen({super.key});

  @override
  State<ReadinessScreen> createState() => _ReadinessScreenState();
}

class _ReadinessScreenState extends State<ReadinessScreen> {
  ReadinessPillar? _pillar;
  final _categoriesKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final engine = state.readiness;
    final all = engine.all.where((r) => r.results.isNotEmpty).toList();
    final overall = engine.overallScore;
    final stats = pillarStats(all,
        appLockOn: state.passwordChecks.lockOnOpen,
        familyConfirmed: confirmPeopleEnabled ? state.familyConfirmed : null);
    final gaps = all.fold<int>(0, (n, r) => n + r.missing.length);
    final byCategory = engine.byCategory
        .where((c) => c.records.any((r) => r.results.isNotEmpty))
        .toList();

    if (all.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
        children: const [
          _Intro(),
          SizedBox(height: 18),
          Surface(
            child: Text(
              'Add your first record in Kya Hai. Readiness then shows what '
              "would help your family act on it if you weren't there.",
              style: TextStyle(color: TijoriTheme.muted),
            ),
          ),
        ],
      );
    }

    if (_pillar != null) {
      return _PillarDetail(
        pillar: _pillar!,
        records: all,
        stats: stats[_pillar]!,
        onBack: () => setState(() => _pillar = null),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Intro(),
              const SizedBox(height: 18),
              _Hero(
                score: overall,
                gaps: gaps,
                onStart: () {
                  final ctx = _categoriesKey.currentContext;
                  if (ctx != null) {
                    Scrollable.ensureVisible(ctx,
                        duration: const Duration(milliseconds: 450),
                        curve: Curves.easeOutCubic);
                  }
                },
              ),
              const SizedBox(height: 18),
              ResponsiveGrid(
                minItemWidth: 160,
                children: [
                  for (final p in ReadinessPillar.values)
                    _PillarCard(
                      pillar: p,
                      stats: stats[p]!,
                      onTap: () => setState(() => _pillar = p),
                    ),
                ],
              ),
              const SizedBox(height: 26),
              KeyedSubtree(
                key: _categoriesKey,
                child: const SectionHead(
                  overline: 'Readiness by category',
                  title: 'Where attention is needed',
                  subtitle: 'Weakest first. Open one to see its records and '
                      'gaps.',
                ),
              ),
              for (final c in byCategory)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _CategoryRow(category: c),
                ),
              const SizedBox(height: 16),
              const _Note(
                '☆ marks a detail that is not yet recorded in Tijori — not a '
                'finding that a document or legal right is missing. '
                'Nomination and inheritance rules differ by asset and law.',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Overline('Family confidence · connected intelligence'),
        SizedBox(height: 8),
        AccentHeadline('Family Readiness.', 'One clear plan.'),
        SizedBox(height: 6),
        Text(
          'Are the things you have built discoverable, provable, protected '
          'and actionable?',
          style: TextStyle(color: TijoriTheme.muted, fontSize: 13.5),
        ),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.score, required this.gaps, required this.onStart});

  final int score;
  final int gaps;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const GlassPill('OUR LEGACY CONFIDENCE', icon: Icons.verified_outlined),
        const SizedBox(height: 18),
        Text.rich(
          TextSpan(children: [
            TextSpan(text: '$score'),
            const TextSpan(
              text: ' / 100',
              style: TextStyle(fontSize: 20, color: Color(0xFFB8C7F2)),
            ),
          ]),
          style: const TextStyle(
              color: Colors.white,
              fontSize: 56,
              fontWeight: FontWeight.w800,
              letterSpacing: -2,
              height: 1),
        ),
        const SizedBox(height: 12),
        const Text('One family. One clear improvement plan.',
            style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5)),
        const SizedBox(height: 8),
        Text(
          '$gaps details across your records would make them easier for '
          'your family to act on. Start with the most important, not '
          'everything at once.',
          style: const TextStyle(color: Color(0xFFD2DBF5), height: 1.5),
        ),
        const SizedBox(height: 18),
        SpotlightButton('Turn gaps into actions',
            primary: true, onTap: onStart),
      ],
    );
    final ring = ProgressRing(
      value: score / 100,
      label: '$score%',
      caption: 'ready',
      size: 150,
      stroke: 13,
      color: TijoriTheme.peach,
      track: Colors.white.withValues(alpha: 0.12),
      textColor: Colors.white,
      captionColor: const Color(0xFFB8C7F2),
    );
    return Spotlight(
      child: LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [text, const SizedBox(height: 20), Center(child: ring)],
          );
        }
        return Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: 24),
            ring,
          ],
        );
      }),
    );
  }
}

const _pillarTints = [
  Color(0xFFEFF2FF),
  Color(0xFFFFF4EC),
  Color(0xFFF0EDFF),
  Color(0xFFEAF3FC),
];

class _PillarCard extends StatelessWidget {
  const _PillarCard({
    required this.pillar,
    required this.stats,
    required this.onTap,
  });

  final ReadinessPillar pillar;
  final PillarStats stats;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Surface(
      radius: 18,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(pillar.icon,
                  bg: _pillarTints[pillar.index], fg: TijoriTheme.accentInk),
              const Spacer(),
              const Icon(Icons.north_east, size: 16, color: Color(0xFF8994A7)),
            ],
          ),
          const SizedBox(height: 14),
          Text(pillar.title,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(pillar.question,
              style: const TextStyle(fontSize: 12, color: TijoriTheme.muted)),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text('${stats.score}% ready',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: TijoriTheme.accentInk)),
              Text('${stats.gaps} to review',
                  style: const TextStyle(
                      fontSize: 11.5, color: TijoriTheme.muted)),
            ],
          ),
          const SizedBox(height: 8),
          ProgressTrack(value: stats.score / 100),
        ],
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.category});

  final CategoryReadiness category;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final c =
        state.categories.where((x) => x.id == category.categoryId).firstOrNull;
    final gap = category.topGap;
    final gaps = category.records.fold<int>(0, (n, r) => n + r.missing.length);
    return Surface(
      radius: 16,
      padding: const EdgeInsets.all(14),
      onTap: () => _showCategory(context, category),
      child: Row(
        children: [
          IconTile(ConnectedInformationRegistry.iconForCategory(c?.icon ?? '')),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(state.categoryName(category.categoryId),
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  gap == null
                      ? '${category.records.length} records · all set'
                      : '$gaps open checks · most common: ${gap.$1}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 11.5, color: TijoriTheme.muted),
                ),
                const SizedBox(height: 8),
                ProgressTrack(value: category.score / 100),
              ],
            ),
          ),
          const SizedBox(width: 12),
          StatusPill('${category.score}%', tone: _tone(category.score)),
        ],
      ),
    );
  }
}

PillTone _tone(int score) => score >= 75
    ? PillTone.done
    : score >= 40
        ? PillTone.review
        : PillTone.blocked;

String _recordName(AppState state, Record r) => r.title.isNotEmpty
    ? r.title
    : r.subtype.isNotEmpty
        ? r.subtype
        : state.categoryName(r.category);

void _showCategory(BuildContext context, CategoryReadiness category) {
  final state = context.read<AppState>();
  final records = [...category.records]
    ..sort((a, b) => a.score.compareTo(b.score));
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          children: [
            SectionHead(
              overline: 'Category readiness',
              title: state.categoryName(category.categoryId),
              subtitle: '${category.score}% · weakest records first',
            ),
            for (final r in records)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _RecordGaps(
                    readiness: r, onClosed: () => Navigator.pop(ctx)),
              ),
          ],
        ),
      ),
    ),
  );
}

/// A record's score with its first few gaps and "Fix this".
class _RecordGaps extends StatelessWidget {
  const _RecordGaps({required this.readiness, this.onClosed, this.pillar});

  final RecordReadiness readiness;
  final VoidCallback? onClosed;

  /// Only show gaps of this pillar.
  final ReadinessPillar? pillar;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final r = readiness.record;
    final missing = [
      for (final m in readiness.missing)
        if (pillar == null || pillarOf(m) == pillar) m,
    ];
    return Surface(
      radius: 16,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(_recordName(state, r),
                    style: const TextStyle(
                        fontSize: 14.5, fontWeight: FontWeight.w800)),
              ),
              StatusPill('${readiness.score}%', tone: _tone(readiness.score)),
            ],
          ),
          const SizedBox(height: 8),
          ProgressTrack(value: readiness.score / 100),
          const SizedBox(height: 8),
          if (missing.isEmpty)
            const Text('✓ All checks here are confirmed',
                style: TextStyle(color: Color(0xFF537E64), fontSize: 12.5))
          else
            for (final m in missing.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('☆  ${m.label}',
                    style: const TextStyle(
                        color: Color(0xFF82643F), fontSize: 12.5)),
              ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
                onPressed: () {
                  onClosed?.call();
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => RecordDetailScreen(record: r)));
                },
                child: const Text('Review gaps'),
              ),
              if (missing.isNotEmpty)
                OutlinedButton(
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
                  onPressed: () {
                    onClosed?.call();
                    showActivityEditor(context, recordId: r.id);
                  },
                  child: const Text('Fix this → task'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PillarDetail extends StatelessWidget {
  const _PillarDetail({
    required this.pillar,
    required this.records,
    required this.stats,
    required this.onBack,
  });

  final ReadinessPillar pillar;
  final List<RecordReadiness> records;
  final PillarStats stats;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final withGaps = [
      for (final r in records)
        if (r.missing.any((m) => pillarOf(m) == pillar)) r,
    ]..sort((a, b) => a.score.compareTo(b.score));
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: const Text('All readiness dimensions'),
                ),
              ),
              const Overline('Four dimensions of family continuity'),
              const SizedBox(height: 8),
              AccentHeadline(pillar.title, 'readiness.'),
              const SizedBox(height: 6),
              Text(pillar.detail,
                  style: const TextStyle(
                      color: TijoriTheme.muted, fontSize: 13.5)),
              const SizedBox(height: 16),
              Surface(
                gradient: const LinearGradient(
                    colors: [Color(0xFFF2EAFB), Color(0xFFFFF5ED)]),
                borderColor: const Color(0xFFE6D8EB),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Overline('${pillar.title} · across all categories'),
                    const SizedBox(height: 6),
                    Text('${stats.score}% checks confirmed',
                        style: const TextStyle(
                            fontSize: 22, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(
                        '${stats.gaps} of ${stats.total} relevant checks still '
                        'to do',
                        style: const TextStyle(color: TijoriTheme.muted)),
                    const SizedBox(height: 10),
                    ProgressTrack(value: stats.score / 100),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const SectionHead(
                overline: 'Next best steps',
                title: 'Turn a gap into progress',
                subtitle: 'Each gap belongs to a real record. Add the detail '
                    'or make it a task.',
              ),
              if (pillar == ReadinessPillar.protected &&
                  !context.watch<AppState>().passwordChecks.lockOnOpen)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Surface(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.lock_open_outlined),
                      title: const Text('Turn on app lock'),
                      subtitle: const Text(
                          'Anyone holding your unlocked phone can open Tijori.'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const PasswordChecksScreen())),
                    ),
                  ),
                ),
              if (pillar == ReadinessPillar.protected && confirmPeopleEnabled)
                if (context.watch<AppState>().familyConfirmed
                    case (final done, final people) when done < people)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Surface(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.verified_user_outlined),
                        title: Text('Confirm your family ($done of $people '
                            'done)'),
                        subtitle: const Text('Best done together: scan each '
                            "other's phones in People."),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const PeopleScreen())),
                      ),
                    ),
                  ),
              if (withGaps.isEmpty)
                const Surface(
                  child: Text('Everything here is confirmed. 🌟',
                      style: TextStyle(color: TijoriTheme.muted)),
                )
              else
                for (final r in withGaps)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _RecordGaps(readiness: r, pillar: pillar),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8F1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF5DDC6)),
      ),
      child: Text(text,
          style: const TextStyle(
              fontSize: 12, color: Color(0xFF856552), height: 1.45)),
    );
  }
}
