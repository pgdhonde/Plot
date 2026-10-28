import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/platform.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/flow_widgets.dart';
import '../widgets/home_widgets.dart';
import '../widgets/tijori_ui.dart';
import 'delete_account_screen.dart';
import 'devices_screen.dart';
import 'link_device_screen.dart';
import 'emergency_kit_screen.dart';
import 'family_plan_screen.dart';
import 'family_universe_screen.dart';
import 'guided_help_screen.dart';
import 'inbox_screen.dart';
import 'lock_screen.dart';
import 'notification_settings_screen.dart';
import 'onboarding_screen.dart';
import 'people_screen.dart';
import 'smart_import_screen.dart';

/// "More" — the Family Studio: guided plans, people, sharing, the family
/// plan and settings, as one grid of tools.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    void push(Widget w) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

    final tools = [
      _Tool(Icons.route_outlined, 'Guided plans',
          'Step-by-step help to sell, rent, renew or claim.',
          () => push(const GuidedPlansPage())),
      _Tool(Icons.document_scanner_outlined, 'File a document',
          'Scan it; Tijori sorts and fills it in on this device.',
          () => push(const SmartImportScreen())),
      _Tool(Icons.groups_outlined, 'People & helpers',
          'Family members and trusted contacts you share with.',
          () => push(const PeopleScreen())),
      _Tool(Icons.folder_shared_outlined, 'Shared with you',
          "Records from families you aren't part of.",
          () => push(const InboxScreen())),
      _Tool(Icons.checklist, 'Family plan',
          'Your checklist of what to add, for everyone.',
          () => push(state.plan.answered
              ? const FamilyPlanScreen()
              : const OnboardingScreen())),
      _Tool(Icons.blur_circular, 'Family universe',
          'Your six worlds and everything in them.',
          () => push(const FamilyUniverseScreen())),
      _Tool(Icons.notifications_outlined, 'Reminders',
          'When and how Tijori reminds you.',
          () => push(const NotificationSettingsScreen())),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Overline('Tijori family studio'),
              const SizedBox(height: 8),
              const AccentHeadline('Family Studio.', 'More than a vault.'),
              const SizedBox(height: 6),
              const Text(
                'A few thoughtful tools to understand your family, protect '
                'information and get important work done.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 13.5),
              ),
              const SizedBox(height: 18),
              Spotlight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const GlassPill('ONE HOUSEHOLD. ONE CONNECTED STORY.'),
                    const SizedBox(height: 18),
                    const Text(
                      'Your family information should lead to confident '
                      'action.',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 23,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.8),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Every tool here works on the same records, tasks and '
                      'people as Kya Hai and Family To-Do.',
                      style: TextStyle(color: Color(0xFFD2DBF5)),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: [
                        SpotlightButton('Add something important',
                            primary: true, onTap: () => showQuickAdd(context)),
                        SpotlightButton('Start a guided plan',
                            onTap: state.records.isEmpty
                                ? null
                                : () => startGuidedPlan(context)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              ResponsiveGrid(
                minItemWidth: 250,
                children: [for (final t in tools) _ToolCard(tool: t)],
              ),
              const SizedBox(height: 26),
              const SectionHead(overline: 'Account', title: 'You'),
              Surface(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: InitialAvatar(state.displayName, size: 40),
                      title: Text(state.displayName.isEmpty
                          ? 'Signed in'
                          : state.displayName),
                      subtitle: Text(state.activeFamily == null
                          ? ''
                          : '${state.activeFamily!.name} family'),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.health_and_safety_outlined),
                      title: const Text('Recovery'),
                      subtitle: const Text('Backup codes and Emergency Kit'),
                      onTap: () => push(const RecoverySettingsScreen()),
                    ),
                    // The web gets its own fixed lock in ADR-008 Part 2.
                    if (!AppPlatform.isWeb) ...[
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.lock_outline),
                        title: const Text('Password checks'),
                        subtitle:
                            const Text('App lock, hidden numbers, deleting'),
                        onTap: () => push(const PasswordChecksScreen()),
                      ),
                    ],
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.devices_outlined),
                      title: const Text('Your devices'),
                      subtitle: const Text('Phones and computers with your keys'),
                      onTap: () => push(const DevicesScreen()),
                    ),
                    // Approving a new device is app-only (ADR-008 §4).
                    if (!state.cryptoRecoveryRequired && !AppPlatform.isWeb) ...[
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.qr_code_2),
                        title: const Text('Link a device'),
                        subtitle: const Text(
                            'Open your details on a computer or another phone'),
                        onTap: () => push(const LinkAnotherDeviceScreen()),
                      ),
                    ],
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.logout),
                      title: const Text('Sign out'),
                      onTap: () => context.read<AppState>().logout(),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.delete_forever_outlined,
                          color: Color(0xFFC5221F)),
                      title: const Text('Delete account',
                          style: TextStyle(color: Color(0xFFC5221F))),
                      onTap: () => push(const DeleteAccountScreen()),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (AppPlatform.isWeb) ...[
                const Text(webHelpMessage,
                    style: TextStyle(fontSize: 12, color: TijoriTheme.muted)),
                const SizedBox(height: 8),
              ],
              const Text(
                'Details are encrypted on your device. Tijori cannot read '
                'them — share only what someone needs.',
                style: TextStyle(fontSize: 11, color: Color(0xFFA3ABB7)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Tool {
  const _Tool(this.icon, this.title, this.text, this.onTap);
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onTap;
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({required this.tool});

  final _Tool tool;

  @override
  Widget build(BuildContext context) {
    return Surface(
      radius: 18,
      onTap: tool.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconTile(tool.icon,
              bg: TijoriTheme.softAccent, fg: TijoriTheme.accentInk),
          const SizedBox(height: 14),
          Text(tool.title,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(tool.text,
              style: const TextStyle(
                  fontSize: 12.5, color: TijoriTheme.muted, height: 1.4)),
          const SizedBox(height: 12),
          const Text('Explore →',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: TijoriTheme.accentInk)),
        ],
      ),
    );
  }
}

/// Guided help as its own page, with a back button.
class GuidedPlansPage extends StatelessWidget {
  const GuidedPlansPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Guided plans')),
      body: const GuidedHelpScreen(),
    );
  }
}

/// The "+" sheet: one small step is enough.
Future<void> showQuickAdd(BuildContext context) async {
  final state = context.read<AppState>();
  final family = state.activeFamily;
  if (family != null && family.isGuest) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text("This is the ${family.name} family's space — you can only "
          'view what they shared. Switch to your own family to add records.'),
    ));
    return;
  }
  void push(Widget w) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      Widget tile(IconData icon, String title, String sub, VoidCallback? go) =>
          Surface(
            radius: 15,
            padding: const EdgeInsets.all(16),
            onTap: go == null
                ? null
                : () {
                    Navigator.pop(ctx);
                    go();
                  },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: go == null ? TijoriTheme.muted : TijoriTheme.accent),
                const SizedBox(height: 10),
                Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 13.5)),
                const SizedBox(height: 3),
                Text(sub,
                    style: const TextStyle(
                        fontSize: 11.5, color: TijoriTheme.muted)),
              ],
            ),
          );
      final noRecords = state.records.isEmpty;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Overline('Add to your family universe'),
              const SizedBox(height: 6),
              const Text('What would you like to take care of?',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6)),
              const SizedBox(height: 4),
              const Text("One small step is enough. We'll keep everything "
                  'connected.',
                  style: TextStyle(color: TijoriTheme.muted)),
              const SizedBox(height: 16),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.45,
                children: [
                  tile(Icons.inventory_2_outlined, 'Add a record',
                      'Start in Kya Hai', () => showAddRecordPicker(context)),
                  tile(Icons.add_task, 'Add a task',
                      noRecords ? 'Add a record first' : 'With a date',
                      noRecords ? null : () => showActivityEditor(context)),
                  tile(Icons.document_scanner_outlined, 'Scan a document',
                      'Sorted on this device',
                      () => push(const SmartImportScreen())),
                  tile(Icons.route_outlined, 'Start a guided plan',
                      noRecords ? 'Add a record first' : 'Turn it into steps',
                      noRecords ? null : () => startGuidedPlan(context)),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
