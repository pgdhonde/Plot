import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import 'activity_screen.dart';
import 'categories_screen.dart';
import 'dashboard_screen.dart';
import 'delete_account_screen.dart';
import 'guided_help_screen.dart';
import 'inbox_screen.dart';
import 'notification_settings_screen.dart';
import 'people_screen.dart';

/// Bottom-nav shell matching the prototype: Home, Kya Hai (categories),
/// Guided help, Activity.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _subs = <StreamSubscription<Object>>[];

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    // Push arrived while the app is open: show it like a normal notification.
    _subs.add(state.push.foreground.listen(
      (n) => state.reminders.showEvent(n.$1, n.$2),
    ));
    // Push tapped: shares and deliveries both land in the Inbox.
    _subs.add(state.push.opened.listen((kind) {
      if (!mounted) return;
      if (kind == 'shared' || kind == 'delivery') {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const InboxScreen()),
        );
      } else if (kind == 'summary') {
        setState(() => _index = 3);
      }
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final pages = [
      DashboardScreen(onOpenActivity: () => setState(() => _index = 3)),
      const CategoriesScreen(),
      const GuidedHelpScreen(),
      const ActivityScreen(),
    ];

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            const Text('tijori',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 20)),
            const Text('.ai',
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 20,
                    color: Color(0xFF245BC1))),
            const SizedBox(width: 10),
            if (state.activeFamily != null)
              Flexible(
                child: Text('· ${state.activeFamily!.name} family',
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 12, color: Colors.black54)),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.group_outlined),
            tooltip: 'People',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PeopleScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.notifications_outlined),
            tooltip: 'Reminders',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                  builder: (_) => const NotificationSettingsScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.inbox_outlined),
            tooltip: 'Inbox',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const InboxScreen()),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Account',
            icon: const Icon(Icons.account_circle_outlined),
            onSelected: (choice) {
              if (choice == 'signout') {
                context.read<AppState>().logout();
              } else if (choice == 'delete') {
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const DeleteAccountScreen(),
                ));
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'signout',
                child: ListTile(
                  leading: Icon(Icons.logout),
                  title: Text('Sign out'),
                ),
              ),
              PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  leading: Icon(Icons.delete_forever_outlined,
                      color: Color(0xFFC5221F)),
                  title: Text('Delete account',
                      style: TextStyle(color: Color(0xFFC5221F))),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (state.cryptoRecoveryRequired) const _KeysMissingBanner(),
          Expanded(child: pages[_index]),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
          NavigationDestination(
              icon: Icon(Icons.grid_view_outlined), label: 'My records'),
          NavigationDestination(
              icon: Icon(Icons.verified_user_outlined), label: 'Guided help'),
          NavigationDestination(
              icon: Icon(Icons.schedule_outlined), label: 'Activity'),
        ],
      ),
    );
  }
}

/// Shown when this device doesn't hold the signed-in account's encryption
/// keys (e.g. the account was created on another device).
class _KeysMissingBanner extends StatelessWidget {
  const _KeysMissingBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFFFF4E5),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.key_off_outlined, color: Color(0xFFB26A00)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              "This device can't open your encrypted details. They can be "
              'read on the device where you created your account. Setting '
              'up another device is not available yet.',
            ),
          ),
        ],
      ),
    );
  }
}
