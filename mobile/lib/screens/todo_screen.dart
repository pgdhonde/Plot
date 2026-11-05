import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/task_board.dart';
import '../widgets/tijori_ui.dart';

/// Kya Karna Hai: every family task in one board (see [TaskBoard]).
class TodoScreen extends StatelessWidget {
  const TodoScreen({super.key, this.onOpenRecords});

  /// Switches to Kya Hai (the records tab).
  final VoidCallback? onOpenRecords;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return RefreshIndicator(
      onRefresh: () => state.loadActivities(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
        children: [
          ContentWidth(
            max: 1440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(state: state),
                const SizedBox(height: 22),
                if (state.records.isEmpty)
                  _EmptyNote(onOpenRecords: onOpenRecords)
                else
                  const TaskBoard(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final add = FilledButton.icon(
      onPressed:
          state.records.isEmpty ? null : () => showActivityEditor(context),
      style: wide
          ? FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18))
          : null,
      icon: const Icon(Icons.add, size: 20),
      label: const Text('Add task',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
    );
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          const TextSpan(
            text: 'Kya Karna Hai',
            children: [
              TextSpan(text: '.', style: TextStyle(color: TijoriTheme.accent)),
            ],
          ),
          style: TextStyle(
            fontSize: wide ? 44 : 34,
            height: 1.1,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.6,
            color: TijoriTheme.ink,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'One simple view of everything that needs doing — from bank '
          'accounts and investments to insurance, property and family '
          'documents.',
          style: TextStyle(color: TijoriTheme.muted, fontSize: 15, height: 1.5),
        ),
      ],
    );
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [title, const SizedBox(height: 14), add],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: title,
          ),
        ),
        const SizedBox(width: 20),
        add,
      ],
    );
  }
}

class _EmptyNote extends StatelessWidget {
  const _EmptyNote({this.onOpenRecords});

  final VoidCallback? onOpenRecords;

  @override
  Widget build(BuildContext context) {
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Add a record first in Kya Hai — a home, a policy, an account — '
            'then add what needs doing for it here.',
            style: TextStyle(color: TijoriTheme.muted, height: 1.5),
          ),
          if (onOpenRecords != null) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: onOpenRecords,
              child: const Text('Go to Kya Hai →'),
            ),
          ],
        ],
      ),
    );
  }
}
