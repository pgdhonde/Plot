import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/grace_widgets.dart';
import '../widgets/home_widgets.dart';
import '../widgets/life_pillars_section.dart';
import '../widgets/member_home.dart';
import '../widgets/readiness_widgets.dart';
import '../widgets/share_widgets.dart';
import '../widgets/tijori_ui.dart';
import 'category_detail_screen.dart';
import 'family_universe_screen.dart';
import 'home_shell.dart' show showFamilySwitcher;
import 'onboarding_screen.dart';
import 'people_screen.dart';
import 'search_screen.dart';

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
    // A member of someone else's family: their records and what was
    // shared with them, by category (no family map or pillars).
    if (state.activeFamily?.isMember ?? false) {
      return MemberHome(onOpenActivity: onOpenActivity);
    }

    final now = DateTime.now();
    final records = state.records;
    final readiness = state.readiness;
    final all = readiness.all;
    final scores = {for (final r in all) r.record.id: r.score};
    final open = state.activities.where((a) => !a.isDone).toList();
    final nextDue = [
      for (final a in open)
        if (a.due != null) a,
    ]..sort((a, b) => a.due!.compareTo(b.due!));

    void push(Widget screen) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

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
                const GraceBanner(),
                FamilyMapCard(
                  greeting: _greetingLine(state.displayName, now),
                  onSearch: () => push(const SearchScreen()),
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
                const SizedBox(height: 30),
                LifePillarsSection(onExploreAll: onOpenRecords),
                const SizedBox(height: 30),
                Surface(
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
                if (records.isNotEmpty) ...[
                  HomeSection(
                    title: 'Recently added',
                    action: readinessEnabled ? 'By category' : null,
                    onAction: readinessEnabled
                        ? () => _showCategoryReadiness(context)
                        : null,
                  ),
                  RecentRecordsStrip(scores: scores),
                ],
                const SizedBox(height: 22),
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
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              const Text('Readiness by category',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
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
  return first.isEmpty ? '${greetingFor(now)}!' : '${greetingFor(now)}, $first';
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
              const Icon(Icons.north_east, size: 17, color: Color(0xFFCBB6CF)),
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
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF85758D))),
        ],
      ),
    );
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

  /// Create the family. The setup questions that used to follow are
  /// switched off for now (features.dart): the user lands on Home.
  Future<void> _create() async {
    // This prompt disappears once the family exists; keep the navigator.
    final navigator = Navigator.of(context);
    final state = context.read<AppState>();
    await state.createFamily(_name.text.trim());
    if (state.families.isEmpty) return;
    await state.loadContacts();
    if (!familySetupQuestionsEnabled) return;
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
                const AccentHeadline('Create your family', 'workspace.',
                    size: 24),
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
