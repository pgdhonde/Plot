import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/family_plan.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'family_plan_screen.dart';
import 'people_screen.dart';

/// A short, friendly setup: who is in the family and what they have. The
/// answers build a personal checklist (the family plan). Answers stay on
/// this device.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;
  late final FamilyPlan _plan = () {
    final current = context.read<AppState>().plan;
    return FamilyPlan(
      members: {...current.members},
      assets: {...current.assets},
      completed: {...current.completed},
      skipped: {...current.skipped},
    );
  }();

  static const _steps = 4;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int page) {
    setState(() => _page = page);
    _pages.animateToPage(
      page,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _finish({bool openPlan = true}) async {
    final state = context.read<AppState>();
    final navigator = Navigator.of(context);
    _plan.answered = true;
    await state.savePlan(_plan);
    if (!mounted) return;
    if (openPlan) {
      await navigator.pushReplacement(
        MaterialPageRoute(builder: (_) => const FamilyPlanScreen()),
      );
    } else {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final family = context.watch<AppState>().activeFamily?.name ?? 'your';
    return Scaffold(
      appBar: AppBar(
        leading: _page == 0
            ? IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Not now',
                onPressed: () => _finish(openPlan: false),
              )
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => _go(_page - 1),
              ),
        title: _StepDots(page: _page, count: _steps),
        centerTitle: true,
        actions: [
          if (_page < _steps - 1)
            TextButton(
              onPressed: () => _finish(openPlan: false),
              child: const Text('Skip'),
            ),
        ],
      ),
      body: PageView(
        controller: _pages,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          _Welcome(onStart: () => _go(1)),
          _ChoicePage(
            title: "Who's in your family?",
            subtitle: "Tap everyone you look after or plan for. We'll suggest "
                'what to keep for each of them.',
            options: [
              for (final m in planMembers) (m.id, m.label, m.icon),
            ],
            selected: _plan.members,
            onToggle: (id) => setState(() => _plan.members.contains(id)
                ? _plan.members.remove(id)
                : _plan.members.add(id)),
            footer: _PeopleHint(),
            onNext: () => _go(2),
          ),
          _ChoicePage(
            title: 'What does your family have?',
            subtitle: 'Tap everything that applies — for you or anyone in the '
                '$family family. No details yet.',
            options: [
              for (final a in planAssets) (a.id, a.label, a.icon),
            ],
            selected: _plan.assets,
            onToggle: (id) => setState(() => _plan.assets.contains(id)
                ? _plan.assets.remove(id)
                : _plan.assets.add(id)),
            onNext: () => _go(3),
          ),
          _Ready(plan: _plan, onDone: _finish),
        ],
      ),
    );
  }
}

class _StepDots extends StatelessWidget {
  const _StepDots({required this.page, required this.count});

  final int page;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == page ? 22 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: i <= page ? TijoriTheme.accent : TijoriTheme.line,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        children: [
          Container(
            height: 150,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: const LinearGradient(
                colors: [TijoriTheme.brand, TijoriTheme.accent],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: const Center(
              child: Wrap(
                spacing: 14,
                children: [
                  Icon(Icons.home_outlined, color: Colors.white, size: 40),
                  Icon(Icons.health_and_safety_outlined,
                      color: Colors.white, size: 40),
                  Icon(Icons.account_balance_outlined,
                      color: Colors.white, size: 40),
                  Icon(Icons.family_restroom_outlined,
                      color: Colors.white, size: 40),
                ],
              ),
            ),
          ),
          const SizedBox(height: 26),
          const Text(
            "Let's set up your family's Tijori",
            style: TextStyle(
              fontSize: 26,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: TijoriTheme.brand,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            "Two quick questions, and we'll make you a checklist — so you "
            "don't have to remember everything at once.",
            style: TextStyle(fontSize: 15, color: TijoriTheme.muted),
          ),
          const SizedBox(height: 22),
          const _Point(
            icon: Icons.groups_outlined,
            title: 'Your whole family, in one place',
            text: "Add your parents', spouse's and children's insurance, "
                'accounts and property — not just your own.',
          ),
          const _Point(
            icon: Icons.edit_note_outlined,
            title: 'Start with what you remember',
            text: 'A name and a number is enough. Add more details and '
                'documents later, or scan a bill to fill them in.',
          ),
          const _Point(
            icon: Icons.lock_outline,
            title: 'Private by design',
            text: 'Details are encrypted on this phone. Nobody — not even '
                'family — sees anything unless you share it.',
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onStart,
            icon: const Icon(Icons.arrow_forward),
            label: const Text("Let's start · 1 minute"),
          ),
        ],
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF4FD),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: TijoriTheme.accent),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(text, style: const TextStyle(color: TijoriTheme.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A grid of tappable tiles (multi-select).
class _ChoicePage extends StatelessWidget {
  const _ChoicePage({
    required this.title,
    required this.subtitle,
    required this.options,
    required this.selected,
    required this.onToggle,
    required this.onNext,
    this.footer,
  });

  final String title;
  final String subtitle;
  final List<(String, String, IconData)> options;
  final Set<String> selected;
  final ValueChanged<String> onToggle;
  final VoidCallback onNext;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: TijoriTheme.brand,
                  ),
                ),
                const SizedBox(height: 6),
                Text(subtitle,
                    style: const TextStyle(color: TijoriTheme.muted)),
                const SizedBox(height: 18),
                GridView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  // Fixed tile height; wider screens get more columns rather
                  // than taller tiles. Phones still show two.
                  gridDelegate:
                      const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    mainAxisExtent: 68,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                  ),
                  children: [
                    for (final (id, label, icon) in options)
                      _Tile(
                        label: label,
                        icon: icon,
                        selected: selected.contains(id),
                        onTap: () => onToggle(id),
                      ),
                  ],
                ),
                if (footer != null) ...[
                  const SizedBox(height: 16),
                  footer!,
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: FilledButton(
              onPressed: onNext,
              child: Text(selected.isEmpty
                  ? 'None of these — continue'
                  : 'Continue · ${selected.length} selected'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? const Color(0xFFE7EFFF) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? TijoriTheme.accent : TijoriTheme.line,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(icon,
                  color: selected ? TijoriTheme.accent : TijoriTheme.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: TijoriTheme.ink,
                  ),
                ),
              ),
              if (selected)
                const Icon(Icons.check_circle,
                    size: 18, color: TijoriTheme.accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _PeopleHint extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.group_add_outlined, color: TijoriTheme.accent),
        title: const Text('Want to share with them later?'),
        subtitle: const Text(
          'Add them to People with their email. They see nothing until you '
          'share something.',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const PeopleScreen()),
        ),
      ),
    );
  }
}

class _Ready extends StatelessWidget {
  const _Ready({required this.plan, required this.onDone});

  final FamilyPlan plan;
  final Future<void> Function() onDone;

  @override
  Widget build(BuildContext context) {
    final items = plan.items;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              children: [
                const Icon(Icons.task_alt, size: 56, color: Color(0xFF1E8E3E)),
                const SizedBox(height: 12),
                Text(
                  'Your plan is ready: ${items.length} things to add',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: TijoriTheme.brand,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Do one at a time — each takes about a minute. You can add '
                  'documents to any of them later.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: TijoriTheme.muted),
                ),
                const SizedBox(height: 18),
                Card(
                  child: Column(
                    children: [
                      for (final item in items.take(6))
                        ListTile(
                          dense: true,
                          leading: Icon(item.icon, color: TijoriTheme.accent),
                          title: Text(item.title),
                        ),
                      if (items.length > 6)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.more_horiz),
                          title: Text('and ${items.length - 6} more'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: FilledButton.icon(
              onPressed: onDone,
              icon: const Icon(Icons.checklist),
              label: const Text('See my plan'),
            ),
          ),
        ],
      ),
    );
  }
}
