import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/platform.dart';
import '../models/plan_models.dart';
import '../screens/download_data_screen.dart';
import '../screens/keep_records_screen.dart';
import '../screens/plans_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';

const _warnInk = Color(0xFF8A1C12);
const _warnTint = Color(0xFFFFF1EE);
const _warnLine = Color(0xFFF4C7BE);

String graceDate(DateTime d) => DateFormat('d MMM yyyy').format(d);

/// "Your free trial" / "Your Premium plan".
String _endedWhat(String? fromPlan) => fromPlan == null || fromPlan == 'trial'
    ? 'free trial'
    : '${planById(fromPlan).name} plan';

/// On Home during the grace period (ADR-018 phase 3): what will be deleted
/// and when, with Subscribe, Choose what to keep and Download my data.
class GraceBanner extends StatelessWidget {
  const GraceBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final plan = state.accountPlan;
    if (plan == null || !plan.inGrace) return const SizedBox.shrink();
    final date = graceDate(plan.graceEndsAt!);
    final what = plan.atRisk?.summary ?? '';
    void push(Widget screen) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

    return Container(
      key: const ValueKey('grace-banner'),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _warnTint,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _warnLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.warning_amber_rounded, color: _warnInk),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Records will be deleted on $date',
                  style: const TextStyle(
                      color: _warnInk,
                      fontWeight: FontWeight.w700,
                      fontSize: 15.5)),
            ),
          ]),
          const SizedBox(height: 8),
          Text(
            'Your ${_endedWhat(plan.graceFromPlan)} has changed. '
            '${what.isEmpty ? 'Some records' : what} '
            "are outside your plan: you can open, "
            "download and delete them, but not change them. They'll be "
            'permanently deleted on $date unless you subscribe.',
            style: const TextStyle(fontSize: 13.5, height: 1.35),
          ),
          if (AppPlatform.isWeb) ...[
            const SizedBox(height: 6),
            const Text('Subscribe in the Tijori app for Android or iPhone.',
                style: TextStyle(fontSize: 13, color: TijoriTheme.muted)),
          ],
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (state.showPlans)
              FilledButton(
                onPressed: () => push(const PlansScreen()),
                child: const Text('Subscribe'),
              ),
            OutlinedButton(
              onPressed: () => push(const KeepRecordsScreen()),
              child: const Text('Choose what to keep'),
            ),
            TextButton(
              onPressed: () => push(const DownloadDataScreen()),
              child: const Text('Download my data'),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Before buying a plan that doesn't include everything they have: what
/// would be deleted. True when they confirm.
Future<bool> showDowngradeWarning(
    BuildContext context, PlanSpec plan, AtRisk lost) async {
  final state = context.read<AppState>();
  final names = [for (final c in lost.categoryIds) state.categoryName(c)];
  const days = 30;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('downgrade-warning'),
      title: Text("${plan.name} doesn't include everything you have"),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('On ${plan.name}, ${lost.summary} would be outside your plan.'),
            if (names.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('Categories: ${names.join(', ')}',
                  style: const TextStyle(color: TijoriTheme.muted)),
            ],
            const SizedBox(height: 10),
            const Text("They'd become view-only for $days days and then be "
                'permanently deleted. You can choose what to keep and '
                'download your data before then.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(ctx, false);
            Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const DownloadDataScreen()));
          },
          child: const Text('Download my data'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _warnInk),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text('Move to ${plan.name}'),
        ),
      ],
    ),
  );
  return ok ?? false;
}
