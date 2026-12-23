import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/platform.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/account_web_view.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/flow_widgets.dart';
import '../widgets/home_widgets.dart';
import '../widgets/tijori_ui.dart';
import '../widgets/vault_doors_layer.dart';
import 'delete_account_screen.dart';
import 'devices_screen.dart';
import 'download_data_screen.dart';
import 'link_device_screen.dart';
import 'partners_screen.dart';
import 'emergency_kit_screen.dart';
import 'guided_help_screen.dart';
import 'lock_screen.dart';
import 'people_screen.dart';
import 'plans_screen.dart';
import 'privacy_controls_screen.dart';
import 'privacy_policy_screen.dart';
import 'smart_import_screen.dart';

/// Account: who you are, the people you share with, recovery, devices,
/// privacy and signing out.
class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    void push(Widget w) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

    // The web: the header with the shield and two cards. Password checks
    // and Link a device stay app-only (ADR-008), as below.
    if (AppPlatform.isWeb) {
      final name = state.displayName.trim();
      return ListenableBuilder(
        listenable: state.doorSounds,
        builder: (context, _) => AccountWebView(
          security: [
            AccountRow(
              letter: name.isEmpty ? '?' : name[0].toUpperCase(),
              title: name.isEmpty ? 'Signed in' : name,
              subtitle: state.activeFamily == null
                  ? null
                  : '${state.activeFamily!.name} family',
            ),
            AccountRow(
              icon: Icons.groups_outlined,
              title: 'People & helpers',
              subtitle: 'Family members and trusted contacts you share with',
              onTap: () => push(const PeopleScreen()),
            ),
            if (state.showPlans)
              AccountRow(
                icon: Icons.workspace_premium_outlined,
                title: 'Your plan',
                subtitle: state.accountPlan?.enforced == true
                    ? state.accountPlan!.label
                    : 'Plans and what each includes',
                onTap: () => push(const PlansScreen()),
              ),
            if (partnerPortalEnabled)
              AccountRow(
                icon: Icons.handshake_outlined,
                title: 'Partners',
                subtitle: 'Your CA, advisors and the documents they send',
                onTap: () => push(const PartnersScreen()),
              ),
            AccountRow(
              icon: Icons.health_and_safety_outlined,
              title: 'Recovery',
              subtitle: 'Backup codes and Emergency Kit',
              onTap: () => push(const RecoverySettingsScreen()),
            ),
            AccountRow(
              icon: Icons.devices_outlined,
              title: 'Your devices',
              subtitle: 'Phones and computers with your keys',
              onTap: () => push(const DevicesScreen()),
            ),
            AccountRow(
              icon: Icons.lock_outline,
              title: 'Privacy & Data Controls',
              subtitle:
                  'Your information, permissions and personal-data rights',
              onTap: () => push(const PrivacyControlsScreen()),
            ),
            AccountRow(
              icon: Icons.download_outlined,
              title: 'Download my data',
              subtitle:
                  'Your records and documents in one file, made on this device',
              onTap: () => push(const DownloadDataScreen()),
            ),
          ],
          others: [
            AccountRow(
              icon: Icons.tour_outlined,
              title: 'Take the app tour',
              subtitle: 'A quick look at the main buttons',
              onTap: state.requestAppTour,
            ),
            AccountRow(
              icon: Icons.privacy_tip_outlined,
              title: 'Privacy policy',
              subtitle: 'How Tijori handles your information',
              onTap: () => push(const PrivacyPolicyScreen()),
            ),
            AccountRow(
              icon: Icons.volume_up_outlined,
              title: 'Vault door sounds',
              subtitle: 'Play sounds as your Tijori opens and locks',
              toggle: (
                value: state.doorSounds.enabled,
                onChanged: state.doorSounds.setEnabled,
              ),
            ),
            AccountRow(
              icon: Icons.logout,
              title: 'Sign out',
              subtitle: 'Sign out of your Tijori account',
              onTap: () => signOutWithDoors(context),
            ),
            AccountRow(
              icon: Icons.delete_forever_outlined,
              title: 'Delete account',
              subtitle: 'Permanently delete your account and data',
              highlight: true,
              onTap: () => push(const DeleteAccountScreen()),
            ),
          ],
          footer: const [
            Text(webHelpMessage,
                style: TextStyle(fontSize: 12, color: TijoriTheme.muted)),
            SizedBox(height: 8),
            Text(
              'Details are encrypted on your device. Tijori cannot read '
              'them — share only what someone needs.',
              style: TextStyle(fontSize: 11, color: Color(0xFFA3ABB7)),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AccentHeadline('Account.', ''),
              const SizedBox(height: 6),
              const Text(
                'Your profile, the people you share with, recovery, devices '
                'and privacy.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 13.5),
              ),
              const SizedBox(height: 18),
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
                      leading: const Icon(Icons.groups_outlined),
                      title: const Text('People & helpers'),
                      subtitle: const Text(
                          'Family members and trusted contacts you share with'),
                      onTap: () => push(const PeopleScreen()),
                    ),
                    if (state.showPlans) ...[
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.workspace_premium_outlined),
                        title: const Text('Your plan'),
                        subtitle: Text(state.accountPlan?.enforced == true
                            ? state.accountPlan!.label
                            : 'Plans and what each includes'),
                        onTap: () => push(const PlansScreen()),
                      ),
                    ],
                    if (partnerPortalEnabled) ...[
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.handshake_outlined),
                        title: const Text('Partners'),
                        subtitle: const Text(
                            'Your CA, advisors and the documents they send'),
                        onTap: () => push(const PartnersScreen()),
                      ),
                    ],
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
                      leading: const Icon(Icons.lock_outline),
                      title: const Text('Privacy & Data Controls'),
                      subtitle: const Text(
                          'Your information, permissions and personal-data '
                          'rights'),
                      onTap: () => push(const PrivacyControlsScreen()),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.download_outlined),
                      title: const Text('Download my data'),
                      subtitle: const Text(
                          'Your records and documents in one file, made on '
                          'this device'),
                      onTap: () => push(const DownloadDataScreen()),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.tour_outlined),
                      title: const Text('Take the app tour'),
                      subtitle: const Text('A quick look at the main buttons'),
                      onTap: state.requestAppTour,
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined),
                      title: const Text('Privacy policy'),
                      subtitle: const Text('How Tijori handles your information'),
                      onTap: () => push(const PrivacyPolicyScreen()),
                    ),
                    const Divider(),
                    ListenableBuilder(
                      listenable: state.doorSounds,
                      builder: (context, _) => SwitchListTile(
                        secondary: const Icon(Icons.volume_up_outlined),
                        title: const Text('Vault door sounds'),
                        subtitle: const Text(
                            'Play sounds as your Tijori opens and locks'),
                        value: state.doorSounds.enabled,
                        onChanged: state.doorSounds.setEnabled,
                      ),
                    ),
                    const Divider(),
                    const AskShareAfterAddSwitch(),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.logout),
                      title: const Text('Sign out'),
                      onTap: () => signOutWithDoors(context),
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
                  if (scanAndPlansEnabled) ...[
                    tile(Icons.document_scanner_outlined, 'Scan a document',
                        'Sorted on this device',
                        () => push(const SmartImportScreen())),
                    tile(Icons.route_outlined, 'Start a guided plan',
                        noRecords ? 'Add a record first' : 'Turn it into steps',
                        noRecords ? null : () => startGuidedPlan(context)),
                  ],
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Turns the "Share with your family?" offer after adding a record on or
/// off (it can also be turned off from the offer itself).
class AskShareAfterAddSwitch extends StatefulWidget {
  const AskShareAfterAddSwitch({super.key});

  @override
  State<AskShareAfterAddSwitch> createState() => _AskShareAfterAddSwitchState();
}

class _AskShareAfterAddSwitchState extends State<AskShareAfterAddSwitch> {
  bool? _ask;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().askShareAfterAdd().then((ask) {
      if (mounted) setState(() => _ask = ask);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      key: const ValueKey('ask-share-after-add'),
      secondary: const Icon(Icons.group_add_outlined),
      title: const Text('Offer to share new records'),
      subtitle: const Text('Ask to share with family after adding a record'),
      value: _ask ?? true,
      onChanged: _ask == null
          ? null
          : (on) async {
              setState(() => _ask = on);
              await context.read<AppState>().setAskShareAfterAdd(on);
            },
    );
  }
}
