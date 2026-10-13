import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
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
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => showFamilySwitcher(context),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEF4FD),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            '${state.activeFamily!.name} family',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF204F9E),
                            ),
                          ),
                        ),
                        const Icon(Icons.expand_more,
                            size: 18, color: Color(0xFF204F9E)),
                      ],
                    ),
                  ),
                ),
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

/// Lists the families this user belongs to; picking one shows its records.
/// Also links to records shared from families they aren't part of.
Future<void> showFamilySwitcher(BuildContext context) async {
  final state = context.read<AppState>();
  final choice = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              'Your families',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              "Each family has its own records. Others in a family only see "
              'what you share with them.',
              style: TextStyle(color: Colors.black54, fontSize: 12.5),
            ),
          ),
          for (final f in state.families)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: const Color(0xFFEEF4FD),
                child: Text(
                  f.name.isEmpty ? '?' : f.name[0].toUpperCase(),
                  style: const TextStyle(color: Color(0xFF204F9E)),
                ),
              ),
              title: Text('${f.name} family'),
              subtitle: Text(_roleLabel(f.role)),
              trailing: f.id == state.activeFamily?.id
                  ? const Icon(Icons.check_circle, color: Color(0xFF1E8E3E))
                  : null,
              onTap: () => Navigator.pop(ctx, f),
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.folder_shared_outlined),
            title: const Text('Shared with you'),
            subtitle: const Text("From families you aren't part of"),
            onTap: () => Navigator.pop(ctx, 'shared'),
          ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('Start a new family'),
            onTap: () => Navigator.pop(ctx, 'new'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  if (choice is Family) {
    if (choice.id != state.activeFamily?.id) await state.switchFamily(choice);
  } else if (choice == 'shared') {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const InboxScreen()),
    );
  } else if (choice == 'new') {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start a new family'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Family name',
            hintText: 'e.g. Kulkarni',
            helperText: "People you share records with will see this name.",
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null && name.isNotEmpty) await state.createFamily(name);
  }
}

String _roleLabel(String role) => switch (role) {
      'owner' => 'You manage this family',
      'viewer' => 'Viewer',
      _ => 'Member',
    };
