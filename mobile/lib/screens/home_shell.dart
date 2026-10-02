import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import 'categories_screen.dart';
import 'dashboard_screen.dart';

/// Bottom-nav shell matching the prototype: Home, Kya Hai (categories),
/// Guided help, Activity.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final pages = [
      const DashboardScreen(),
      const CategoriesScreen(),
      const _Placeholder(title: 'Guided help', subtitle: 'Monetisation & emergency flows'),
      const _Placeholder(title: 'Activity', subtitle: 'Tasks, alerts, risks & notifications'),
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
                    style: const TextStyle(fontSize: 12, color: Colors.black54)),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Sign out',
            onPressed: () => context.read<AppState>().logout(),
          ),
        ],
      ),
      body: pages[_index],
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

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.black54)),
          ],
        ),
      ),
    );
  }
}
