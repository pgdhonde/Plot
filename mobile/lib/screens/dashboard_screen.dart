import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/family_worlds.dart';
import '../core/readiness.dart';
import '../core/readiness_pillars.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/home_widgets.dart';
import '../widgets/readiness_widgets.dart';
import '../widgets/share_widgets.dart';
import '../widgets/tijori_ui.dart';
import 'category_detail_screen.dart';
import 'family_plan_screen.dart';
import 'family_universe_screen.dart';
import 'home_shell.dart' show showFamilySwitcher;
import 'onboarding_screen.dart';
import 'people_screen.dart';
import 'search_screen.dart';
import 'smart_import_screen.dart';

/// Today: the household at a glance, the four questions, what's coming up
/// and how ready the family is.
class DashboardScreen extends StatelessWidget {
  const DashboardScreen({
    super.key,
    this.onOpenActivity,
    this.onOpenRecords,
    this.onOpenReadiness,
  });

  /// Switches to Family To-Do.
  final VoidCallback? onOpenActivity;

  /// Switches to Kya Hai.
  final VoidCallback? onOpenRecords;

  /// Switches to Family Readiness.
  final VoidCallback? onOpenReadiness;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    if (state.families.isEmpty) {
      return _CreateFamilyPrompt();
    }
    if (state.activeFamily?.isGuest ?? false) {
      return const _GuestFamilyHome();
    }

    final now = DateTime.now();
    final records = state.records;
    final readiness = state.readiness;
    final all = readiness.all;
    final scores = {for (final r in all) r.record.id: r.score};
    final everything = [...records, ...state.sharedInFamily];
    final worldsCovered = familyWorlds
        .where((w) =>
            everything.any((r) => w.categoryIds.contains(r.category)))
        .length;
    final open = state.activities.where((a) => !a.isDone).toList();
    final nextDue = [
      for (final a in open)
        if (a.due != null) a,
    ]..sort((a, b) => a.due!.compareTo(b.due!));

    void push(Widget screen) => Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => screen));

    return RefreshIndicator(
      onRefresh: () => state.loadFamilies(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 110),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Overline(
                  '✳  Your household edition  ·  '
                  '${state.activeFamily?.name ?? ''} family',
                ),
                const SizedBox(height: 14),
                _HouseholdHero(
                  greeting: _greetingLine(state.displayName, now),
                  score: readiness.overallScore,
                  records: records.length,
                  worlds: worldsCovered,
                  open: open.length,
                  helpers: state.contacts.length,
                  onNext: onOpenActivity,
                  onSearch: () => push(const SearchScreen()),
                  onExplain: () => showReadinessExplainer(context),
                ),
                const _Kicker(
                  'Four questions. One connected life.',
                  'Navigate life on your terms.',
                ),
                ResponsiveGrid(
                  minItemWidth: 160,
                  children: [
                    _PillarTile(
                      tint: const Color(0xFFFFF0E7),
                      icon: Icons.grid_view_rounded,
                      title: 'Kya Hai',
                      line: '${records.length} records & family details',
                      onTap: onOpenRecords,
                    ),
                    _PillarTile(
                      tint: const Color(0xFFF0EAFC),
                      icon: Icons.task_alt,
                      title: 'Kya Karna Hai',
                      line: '${open.length} open family actions',
                      onTap: onOpenActivity,
                    ),
                    _PillarTile(
                      tint: const Color(0xFFFFF8E7),
                      icon: Icons.favorite_border,
                      title: 'Kaun Karega',
                      line: '${state.contacts.length} family & helpers',
                      onTap: () => push(const PeopleScreen()),
                    ),
                    _PillarTile(
                      tint: const Color(0xFFEEEAFF),
                      icon: Icons.schedule,
                      title: 'Due dates',
                      line: nextDue.isEmpty
                          ? 'Plan a date'
                          : 'Next: '
                              '${DateFormat('d MMM').format(nextDue.first.due!)}',
                      onTap: onOpenActivity,
                    ),
                  ],
                ),
                const _Kicker(
                  'Less to remember. More peace of mind.',
                  "Let's make progress today.",
                ),
                const _PlanCard(),
                _TwoUp(
                  left: Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionHead(
                          overline: 'Who & when',
                          title: 'Coming up',
                          action: onOpenActivity == null ? null : 'See all',
                          onAction: onOpenActivity,
                        ),
                        ComingUpCard(onSeeAll: onOpenActivity),
                      ],
                    ),
                  ),
                  right: _ReadinessBox(
                    score: readiness.overallScore,
                    records: all,
                    onOpen: onOpenReadiness,
                  ),
                ),
                HomeSection(
                  title: 'Your worlds',
                  action: 'Explore',
                  onAction: () => push(const FamilyUniverseScreen()),
                ),
                const WorldsStrip(),
                if (records.isNotEmpty) ...[
                  HomeSection(
                    title: 'Recently added',
                    action: 'By category',
                    onAction: () => _showCategoryReadiness(context),
                  ),
                  RecentRecordsStrip(scores: scores),
                ],
                const _Kicker(
                  'More than a digital vault',
                  'Pick up any thread of family life.',
                ),
                ResponsiveGrid(
                  minItemWidth: 200,
                  children: [
                    _StudioTile(
                        Icons.document_scanner_outlined,
                        'Scan a document',
                        'Sorted on this device',
                        () => push(const SmartImportScreen())),
                    _StudioTile(Icons.add_circle_outline, 'Add a record',
                        'A name and a number is enough',
                        () => showAddRecordPicker(context)),
                    _StudioTile(
                        Icons.checklist,
                        'Family plan',
                        'Your checklist for everyone',
                        () => push(state.plan.answered
                            ? const FamilyPlanScreen()
                            : const OnboardingScreen())),
                    _StudioTile(Icons.blur_circular, 'Family universe',
                        'Six worlds, one family',
                        () => push(const FamilyUniverseScreen())),
                  ],
                ),
                const SizedBox(height: 22),
                TipCard(now: now),
                SharedInFamilyList(records: state.sharedInFamily),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showCategoryReadiness(BuildContext context) {
    final state = context.read<AppState>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              const Text('Readiness by category',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              CategoryReadinessList(
                onOpen: (categoryId) {
                  final category = state.categories
                      .where((c) => c.id == categoryId)
                      .firstOrNull;
                  if (category == null) return;
                  Navigator.pop(ctx);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          CategoryDetailScreen(category: category)));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _greetingLine(String name, DateTime now) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  return first.isEmpty
      ? '${greetingFor(now)}!'
      : '${greetingFor(now)}, $first';
}

/// The navy household hero: what you have, how ready it is and the next
/// best move — with a readiness orbit on wide screens.
class _HouseholdHero extends StatelessWidget {
  const _HouseholdHero({
    required this.greeting,
    required this.score,
    required this.records,
    required this.worlds,
    required this.open,
    required this.helpers,
    required this.onNext,
    required this.onSearch,
    required this.onExplain,
  });

  final String greeting;
  final int score;
  final int records;
  final int worlds;
  final int open;
  final int helpers;
  final VoidCallback? onNext;
  final VoidCallback onSearch;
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
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(greeting,
            style: const TextStyle(
                color: Color(0xFFFFD0B3),
                fontSize: 13,
                letterSpacing: 0.4,
                fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        const AccentHeadline(
          "Everything you've built.",
          'Beautifully taken care of.',
          size: 32,
          color: Colors.white,
          accentColor: Color(0xFFFFD0B3),
        ),
        const SizedBox(height: 12),
        Text(_mood,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        const Text(
          'See what your family has, discover what needs attention, choose '
          "the next step and know who's taking care of it.",
          style: TextStyle(color: Color(0xFFD2DBF5), height: 1.55),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 9,
          runSpacing: 9,
          children: [
            SpotlightButton('Show my next best move',
                primary: true, onTap: onNext),
            SpotlightButton('Find anything',
                icon: Icons.search, onTap: onSearch),
          ],
        ),
      ],
    );
    return Spotlight(
      child: LayoutBuilder(builder: (context, c) {
        if (c.maxWidth < 640) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              text,
              const SizedBox(height: 18),
              Row(
                children: [
                  GestureDetector(
                    onTap: onExplain,
                    child: ProgressRing(
                      value: score / 100,
                      label: '$score',
                      caption: 'ready',
                      size: 84,
                      stroke: 8,
                      color: TijoriTheme.peach,
                      track: Colors.white.withValues(alpha: 0.12),
                      textColor: Colors.white,
                      captionColor: const Color(0xFFB8C7F2),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        GlassPill('$records records'),
                        GlassPill('$open open'),
                        GlassPill('$worlds worlds'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          );
        }
        return Row(
          children: [
            Expanded(flex: 126, child: text),
            Expanded(
              flex: 74,
              child: Center(
                child: _Orbit(
                  score: score,
                  tags: [
                    '$worlds / ${familyWorlds.length} worlds',
                    '$records records',
                    '$open open actions',
                    '$helpers trusted people',
                  ],
                  onTap: onExplain,
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}

class _Orbit extends StatelessWidget {
  const _Orbit({required this.score, required this.tags, required this.onTap});

  final int score;
  final List<String> tags;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Widget tag(String t) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF9F4),
            borderRadius: BorderRadius.circular(10),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x6E1F1027),
                  blurRadius: 25,
                  offset: Offset(0, 10)),
            ],
          ),
          child: Text('✧ $t',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF493359))),
        );
    Widget ring(double size, {bool filled = false}) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: filled ? Colors.white.withValues(alpha: 0.04) : null,
            border: Border.all(color: Colors.white.withValues(alpha: 0.17)),
          ),
        );
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 300,
        height: 270,
        child: Stack(
          alignment: Alignment.center,
          children: [
            ring(250, filled: true),
            ring(200),
            Container(
              width: 112,
              height: 112,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFFFCA9E),
                boxShadow: [
                  BoxShadow(
                      color: Color(0x77180D23),
                      blurRadius: 30,
                      offset: Offset(0, 16)),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('$score%',
                      style: const TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.4,
                          color: Color(0xFF56324B))),
                  const Text('READY TODAY',
                      style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF56324B))),
                ],
              ),
            ),
            Positioned(left: 0, top: 34, child: tag(tags[0])),
            Positioned(right: 0, top: 70, child: tag(tags[1])),
            Positioned(left: 14, bottom: 14, child: tag(tags[2])),
            Positioned(right: 0, bottom: 40, child: tag(tags[3])),
          ],
        ),
      ),
    );
  }
}

class _Kicker extends StatelessWidget {
  const _Kicker(this.overline, this.title);

  final String overline;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 30, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Overline(overline, color: const Color(0xFFC78678)),
          const SizedBox(height: 4),
          Text(title,
              style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.9,
                  color: TijoriTheme.ink)),
        ],
      ),
    );
  }
}

class _PillarTile extends StatelessWidget {
  const _PillarTile({
    required this.tint,
    required this.icon,
    required this.title,
    required this.line,
    this.onTap,
  });

  final Color tint;
  final IconData icon;
  final String title;
  final String line;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Surface(
      color: tint,
      borderColor: const Color(0xFFEEE2E9),
      radius: 18,
      padding: const EdgeInsets.all(18),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(icon,
                  size: 42,
                  bg: Colors.white.withValues(alpha: 0.62),
                  fg: TijoriTheme.accentInk),
              const Spacer(),
              const Icon(Icons.north_east,
                  size: 17, color: Color(0xFFCBB6CF)),
            ],
          ),
          const SizedBox(height: 14),
          Text(title,
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: Color(0xFF30233B))),
          const SizedBox(height: 3),
          Text(line,
              style:
                  const TextStyle(fontSize: 11.5, color: Color(0xFF85758D))),
        ],
      ),
    );
  }
}

class _ReadinessBox extends StatelessWidget {
  const _ReadinessBox({
    required this.score,
    required this.records,
    required this.onOpen,
  });

  final int score;
  final List<RecordReadiness> records;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final stats = pillarStats(records,
        appLockOn: state.passwordChecks.lockOnOpen,
        familyConfirmed: state.familyConfirmed);
    return Surface(
      color: const Color(0xFFE9E1F7),
      borderColor: const Color(0xFFE6DDF4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Overline('Family readiness', color: Color(0xFFA3738C)),
          const SizedBox(height: 6),
          Text('$score% of what matters is in place',
              style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7,
                  color: Color(0xFF2A2339))),
          const SizedBox(height: 8),
          const Text(
            'Discoverable. Provable. Protected. Actionable. See exactly '
            'which protections need attention.',
            style: TextStyle(
                fontSize: 12.5, color: Color(0xFF786B8A), height: 1.5),
          ),
          const SizedBox(height: 14),
          for (final p in ReadinessPillar.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(p.title,
                        style: const TextStyle(
                            fontSize: 11.5, color: Color(0xFF5E4B6E))),
                  ),
                  Expanded(
                      child: ProgressTrack(
                          value: stats[p]!.score / 100, height: 7)),
                  SizedBox(
                    width: 40,
                    child: Text('${stats[p]!.score}%',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF493377),
              minimumSize: const Size(64, 42),
            ),
            onPressed: onOpen,
            child: const Text('Explore my readiness ↗'),
          ),
        ],
      ),
    );
  }
}

class _StudioTile extends StatelessWidget {
  const _StudioTile(this.icon, this.title, this.line, this.onTap);

  final IconData icon;
  final String title;
  final String line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Surface(
      radius: 16,
      padding: const EdgeInsets.all(16),
      onTap: onTap,
      child: Row(
        children: [
          IconTile(icon, size: 40, bg: TijoriTheme.softAccent),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 13.5)),
                Text(line,
                    style: const TextStyle(
                        fontSize: 11.5, color: TijoriTheme.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Side by side when wide, stacked when narrow.
class _TwoUp extends StatelessWidget {
  const _TwoUp({required this.left, required this.right});

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < 760) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, const SizedBox(height: 14), right],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 14, child: left),
            const SizedBox(width: 16),
            Expanded(flex: 9, child: right),
          ],
        ),
      );
    });
  }
}

/// Someone else's family that put this user on its people list: only the
/// records it shared with them, read-only (ADR-003).
class _GuestFamilyHome extends StatelessWidget {
  const _GuestFamilyHome();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final family = state.activeFamily!;
    final hasOwn = state.families.any((f) => !f.isGuest);
    return RefreshIndicator(
      onRefresh: () => state.loadFamilies(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 110),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Overline('✳  Shared with you  ·  ${family.name} family'),
                const SizedBox(height: 14),
                Surface(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      const Icon(Icons.visibility_outlined,
                          color: TijoriTheme.brand),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'The ${family.name} family added you to their '
                          'people. You see only what they share with you, '
                          'and you can view it but not change it.',
                          style: const TextStyle(height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
                if (state.sharedInFamily.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      "They haven't shared anything with you yet.",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: TijoriTheme.muted),
                    ),
                  )
                else
                  SharedInFamilyList(records: state.sharedInFamily),
                const SizedBox(height: 22),
                OutlinedButton.icon(
                  icon: const Icon(Icons.swap_horiz),
                  label: Text(hasOwn
                      ? 'Back to your own family'
                      : 'Switch family or start your own'),
                  onPressed: () => showFamilySwitcher(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateFamilyPrompt extends StatefulWidget {
  @override
  State<_CreateFamilyPrompt> createState() => _CreateFamilyPromptState();
}

class _CreateFamilyPromptState extends State<_CreateFamilyPrompt> {
  final _name = TextEditingController(text: 'My Family');

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Create the family, then go straight to the short setup (skippable).
  Future<void> _create() async {
    // This prompt disappears once the family exists; keep the navigator.
    final navigator = Navigator.of(context);
    final state = context.read<AppState>();
    await state.createFamily(_name.text.trim());
    if (state.families.isEmpty) return;
    await state.loadContacts();
    navigator.push(MaterialPageRoute(
      builder: (_) => const OnboardingScreen(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Surface(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Overline('Welcome to Tijori'),
                const SizedBox(height: 8),
                const AccentHeadline(
                    'Create your family', 'workspace.', size: 24),
                const SizedBox(height: 8),
                const Text('Your records and permissions follow the family.',
                    style: TextStyle(color: TijoriTheme.muted)),
                const SizedBox(height: 20),
                TextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: 'Family name',
                      helperText: 'People you share records with will see '
                          'this name.',
                      helperMaxLines: 2,
                    )),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: state.loading ? null : _create,
                  child: const Text('Create family'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Before setup: an invitation to the 1-minute setup. After: progress on
/// the family plan and the next thing to add.
class _PlanCard extends StatelessWidget {
  const _PlanCard();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final plan = state.plan;
    if (!plan.answered) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Surface(
          gradient: const LinearGradient(
              colors: [Color(0xFFF2F1FF), Color(0xFFFFF9F5)]),
          borderColor: const Color(0xFFEAE7F5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Overline('Your most important next step'),
              const SizedBox(height: 8),
              const Text(
                'Not sure where to start?',
                style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.7),
              ),
              const SizedBox(height: 6),
              const Text(
                "Answer two quick questions — who's in your family and what "
                "you have — and we'll make you a checklist. Include your "
                "parents' and children's things too.",
                style: TextStyle(color: TijoriTheme.muted, height: 1.5),
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const OnboardingScreen()),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Set up in 1 minute'),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final (done, total) = plan.progress(state.records);
    final remaining = plan.remaining(state.records);
    final next = remaining.isEmpty ? null : remaining.first;
    void openPlan() => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const FamilyPlanScreen()),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlanProgressCard(
            done: done,
            total: total,
            next: next,
            onTap: next == null ? openPlan : () => addPlanItem(context, next),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: openPlan,
              child: const Text('See full plan'),
            ),
          ),
        ],
      ),
    );
  }
}
