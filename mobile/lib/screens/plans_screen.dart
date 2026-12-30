import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/apple_terms.dart';
import '../core/billing_service.dart' show PlanStore;
import '../core/platform.dart';
import '../models/plan_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/grace_widgets.dart';
import '../widgets/signup_consent.dart' show showTrialNotice;
import 'privacy_policy_screen.dart';

const _indigo = Color(0xFF4338CA);
const _indigoSoft = Color(0xFFEEF0FF);
const _line = Color(0xFFE3E6F0);

/// The plans page (ADR-018): the phone layout on narrow screens, four cards
/// and a detailed comparison on wide ones (the web). Buying is Play Billing
/// only, so the web never offers a payment.
class PlansScreen extends StatefulWidget {
  const PlansScreen({super.key, this.reason, this.atSignup = false});

  /// Why it was opened, e.g. the limit that was reached.
  final String? reason;

  /// Right after sign-up: "Choose your plan". No back arrow; it closes when
  /// they continue with the free trial or a bought plan is confirmed.
  final bool atSignup;

  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  /// The plan the person tapped; until then, [_suggested].
  String? _picked;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    if (state.accountPlan == null) state.loadAccountPlan();
  }

  /// Leaves the page: at sign-up past the blocked back button.
  void _leave() {
    if (_closed) return;
    if (widget.atSignup) {
      _closed = true;
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  /// At sign-up, a paid plan confirmed by the server moves them on.
  static bool _paid(PlanStatus? s) => s != null && s.enforced && s.isStorePlan;

  /// Premium, or the plan above a paid one they already have.
  static String _suggested(PlanStatus? current) {
    if (current != null && current.enforced && !current.isTrial) {
      final next = plans.indexWhere((p) => p.id == current.planId) + 1;
      if (next > 0 && next < plans.length) return plans[next].id;
    }
    return recommendedPlanId;
  }

  Future<void> _choose(PlanSpec plan) async {
    if (plan.isFree) {
      if (widget.atSignup) {
        unawaited(_continueWithTrial());
      } else if (_onPaidPlan(context.read<AppState>().accountPlan)) {
        _showManageSubscription(context);
      }
      return;
    }
    if (AppPlatform.isWeb) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${plan.name}: ${plan.priceLabel} a year'),
          content: const Text(
              'Subscriptions are bought in the Tijori app for Android '
              '(through Google Play) or iPhone (through the App Store). Once '
              'you subscribe there, your plan works here too.'),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
      return;
    }
    final state = context.read<AppState>();
    if (state.billing == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Plans are bought in the Tijori app for Android or '
            'iPhone.'),
      ));
      return;
    }
    // Bought in the other store: changed there, so nobody pays twice.
    if (state.planManagedElsewhere != null) {
      unawaited(_showManageSubscription(context));
      return;
    }
    // The background check after sign-in may not have answered yet (or
    // failed): ask the server once more before saying no.
    if (state.billing!.isApple && !state.appleIap &&
        !await state.ensureAppleSelling()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Plans can't be bought on iPhone yet."),
      ));
      return;
    }
    unawaited(_buyAfterWarning(state, plan));
  }

  /// "Continue with free trial" (ADR-018 amendment, 2026-12-23): the trial
  /// notice, then the acknowledgement saved in the consent ledger, then on.
  /// Not saved (offline): they stay here and can try again.
  bool _acknowledging = false;
  Future<void> _continueWithTrial() async {
    if (_acknowledging) return;
    final state = context.read<AppState>();
    final plan = state.accountPlan;
    final endsOn = plan != null && plan.isTrial && plan.endsAt != null
        ? plan.endsAt!
        : trialEndFrom(DateTime.now());
    if (!await showTrialNotice(context, endsOn: endsOn) || !mounted) return;
    _acknowledging = true;
    try {
      await state.acknowledgeTrialNotice();
      if (mounted) _leave();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Couldn't save that. Check your connection and "
              'try again.')));
    } finally {
      _acknowledging = false;
    }
  }

  /// Moving down (the trial counts as Premium), or anything already waiting
  /// to be deleted: the plan may not keep everything. Upgrades skip the check.
  static bool _mayLose(PlanStatus? current, PlanSpec target) {
    if (current == null || !current.enforced) return false;
    if (current.inGrace) return true;
    final now = plans.indexWhere((p) => p.id == current.planId);
    return plans.indexWhere((p) => p.id == target.id) < now;
  }

  /// A plan that doesn't include everything they have (ADR-018 §4): say
  /// exactly what would be deleted, and buy only once they confirm.
  Future<void> _buyAfterWarning(AppState state, PlanSpec plan) async {
    if (_mayLose(state.accountPlan, plan)) {
      AtRisk? lost;
      try {
        lost = await state.previewPlan(plan.id);
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("Couldn't check your records. Try again.")));
        return;
      }
      if (!mounted) return;
      if (!lost.isEmpty) {
        final ok = await showDowngradeWarning(context, plan, lost);
        if (!ok || !mounted) return;
      }
    }
    await state.buyPlan(plan.id);
  }

  @override
  Widget build(BuildContext context) {
    final status = context.watch<AppState>().accountPlan;
    if (widget.atSignup && _paid(status) && !_closed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _leave();
      });
    }
    final page = Scaffold(
      backgroundColor: const Color(0xFFF8F9FD),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF8F9FD),
        automaticallyImplyLeading: !widget.atSignup,
        title: Text(widget.atSignup ? 'Choose your plan' : 'Plans'),
      ),
      body: LayoutBuilder(
        builder: (context, c) => c.maxWidth >= 900
            ? _WidePlans(
                status: status,
                reason: widget.reason,
                atSignup: widget.atSignup,
                onChoose: _choose,
              )
            : _NarrowPlans(
                status: status,
                reason: widget.reason,
                atSignup: widget.atSignup,
                selected: _picked ?? _suggested(status),
                onSelect: (id) => setState(() => _picked = id),
                onChoose: _choose,
              ),
      ),
    );
    // At sign-up the back button doesn't skip the choice; the free trial is
    // one tap away on the page.
    return widget.atSignup ? PopScope(canPop: false, child: page) : page;
  }
}

/// The button text for [plan] on this platform.
String _cta(PlanSpec plan, PlanStatus? status,
    {bool long = false,
    String? playPrice,
    bool atSignup = false,
    PlanStore? elsewhere,
    bool apple = false}) {
  if (_isCurrent(plan, status)) return 'Your current plan';
  if (plan.isFree && atSignup) return _continueTrial;
  // Outside sign-up, Free isn't something to "continue with": a paid plan
  // moves to Free by cancelling in the store; otherwise they're on it.
  if (plan.isFree && _onPaidPlan(status)) return 'Manage subscription';
  if (plan.isFree && status?.isTrial == true) return "You're on the free trial";
  if (plan.isFree) return 'Your current plan';
  if (AppPlatform.isWeb) return 'Subscribe in the Tijori app';
  if (elsewhere == PlanStore.apple) return 'Change your plan on your iPhone';
  if (elsewhere == PlanStore.play) return 'Change your plan in the Android app';
  if (apple && long) {
    return 'Subscribe to ${plan.name} — ${playPrice ?? plan.priceLabel}/year';
  }
  return long
      ? 'Start with ${plan.name} — ${playPrice ?? plan.priceLabel}'
      : 'Choose ${plan.name}';
}

bool _isCurrent(PlanSpec plan, PlanStatus? status) =>
    status != null &&
    status.enforced &&
    !status.isTrial &&
    status.planId == plan.id;

/// A paid plan (not the trial, not Free).
bool _onPaidPlan(PlanStatus? s) =>
    s != null && s.enforced && !s.isTrial && !s.spec.isFree;

/// Whether the plan's button does anything. Outside sign-up, Free does only
/// for a paid plan (it explains how to cancel in the store). A plan bought
/// in the other store is changed there.
bool _canChoose(PlanSpec plan, PlanStatus? status,
    {required bool atSignup, PlanStore? elsewhere}) {
  if (_isCurrent(plan, status)) return false;
  if (plan.isFree && !atSignup) return _onPaidPlan(status);
  if (elsewhere != null) return false;
  return true;
}

// =============================================================================
// Phone
// =============================================================================

class _NarrowPlans extends StatefulWidget {
  const _NarrowPlans({
    required this.status,
    required this.reason,
    required this.atSignup,
    required this.selected,
    required this.onSelect,
    required this.onChoose,
  });

  final PlanStatus? status;
  final String? reason;
  final bool atSignup;
  final String selected;
  final ValueChanged<String> onSelect;
  final ValueChanged<PlanSpec> onChoose;

  @override
  State<_NarrowPlans> createState() => _NarrowPlansState();
}

class _NarrowPlansState extends State<_NarrowPlans> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final plan = planById(widget.selected);
    final state = context.watch<AppState>();
    final elsewhere = state.planManagedElsewhere;
    final canChoose = _canChoose(plan, widget.status,
        atSignup: widget.atSignup, elsewhere: elsewhere);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
      children: [
        const Text('Choose how your family stays prepared',
            style: TextStyle(
                fontSize: 26,
                height: 1.15,
                fontWeight: FontWeight.w800,
                color: TijoriTheme.ink)),
        const SizedBox(height: 8),
        const Text(
            'Start with what works for you. You can upgrade anytime as your '
            "family's needs grow.",
            style: TextStyle(color: TijoriTheme.muted, fontSize: 14.5)),
        if (widget.atSignup) ...[
          const SizedBox(height: 12),
          const _SignupNote(),
        ],
        if (widget.reason != null) ...[
          const SizedBox(height: 12),
          _ReasonBanner(widget.reason!),
        ],
        if (widget.status?.enforced == true && !widget.atSignup) ...[
          const SizedBox(height: 12),
          _CurrentPlanBanner(widget.status!),
        ],
        const SizedBox(height: 14),
        const _FamilyArt(height: 150),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final p in plans) ...[
              Expanded(
                child: _PlanTile(
                  key: ValueKey('plan-tile-${p.id}'),
                  plan: p,
                  selected: p.id == widget.selected,
                  onTap: () => widget.onSelect(p.id),
                ),
              ),
              if (p != plans.last) const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFC7CCF5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(plan.title,
                        style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: _indigo)),
                  ),
                  if (plan.id == recommendedPlanId) const _Badge('Recommended'),
                ],
              ),
              const SizedBox(height: 4),
              Text(plan.tagline,
                  style:
                      const TextStyle(color: TijoriTheme.muted, fontSize: 13)),
              const SizedBox(height: 8),
              for (final h in plan.highlights.take(_all ? 99 : 5)) _Check(h),
              if (_all) ...[
                const Divider(height: 22),
                for (final row in _comparisonRows())
                  _KeyValue(row.label, row.value(plan)),
              ],
              Center(
                child: TextButton.icon(
                  onPressed: () => setState(() => _all = !_all),
                  iconAlignment: IconAlignment.end,
                  icon: Icon(_all ? Icons.expand_less : Icons.expand_more),
                  label: Text(_all ? 'Show less' : 'See all features'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Stats(plan),
        if (plan.isFree && !widget.atSignup && _onPaidPlan(widget.status)) ...[
          const SizedBox(height: 12),
          _ReasonBanner(widget.status!.isApple
              ? 'To move to Free, cancel your subscription in your '
                  "iPhone's Settings → your name → Subscriptions. Your plan "
                  'stays until the end of the year you paid for.'
              : 'To move to Free, cancel your subscription in Google Play. '
                  'Your plan stays until the end of the year you paid for.'),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: canChoose ? () => widget.onChoose(plan) : null,
          style: FilledButton.styleFrom(
            backgroundColor: _indigo,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                    _cta(plan, widget.status,
                        long: true,
                        atSignup: widget.atSignup,
                        elsewhere: elsewhere,
                        apple: state.billing?.isApple == true,
                        playPrice: state.billing?.priceFor(plan.id)),
                    style: const TextStyle(
                        fontWeight: FontWeight.w800, fontSize: 16)),
              ),
              if (canChoose) ...[
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward, size: 20),
              ],
            ],
          ),
        ),
        // Only at sign-up: elsewhere the back arrow leaves without buying.
        if (widget.atSignup && !plan.isFree)
          TextButton(
            onPressed: () => widget.onChoose(planById('free')),
            child: const Text(_continueTrial,
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        _BillingPanel(planId: plan.id),
        const SizedBox(height: 6),
        const _PrivateLine(),
      ],
    );
  }
}

class _PlanTile extends StatelessWidget {
  const _PlanTile({
    super.key,
    required this.plan,
    required this.selected,
    required this.onTap,
  });

  final PlanSpec plan;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : TijoriTheme.ink;
    return Semantics(
      selected: selected,
      button: true,
      label: '${plan.title} plan',
      child: Material(
        color: selected ? _indigo : Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 118),
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? _indigo : _line),
            ),
            child: Column(
              children: [
                Icon(plan.icon,
                    color: selected ? Colors.white : _indigo, size: 26),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(plan.priceLabel,
                      style: TextStyle(
                          color: fg,
                          fontWeight: FontWeight.w800,
                          fontSize: 16)),
                ),
                if (!plan.isFree)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(plan.name,
                        style: TextStyle(color: fg, fontSize: 12)),
                  ),
                if (plan.isFree) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF1C7),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text('2 months\npremium access',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF7A5300))),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats(this.plan);

  final PlanSpec plan;

  @override
  Widget build(BuildContext context) {
    Widget stat(IconData icon, String value, String label) => Expanded(
          child: Column(
            children: [
              Icon(icon, color: _indigo, size: 26),
              const SizedBox(height: 4),
              Text(value,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(label,
                  style:
                      const TextStyle(fontSize: 12, color: TijoriTheme.muted)),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F3FB),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          stat(Icons.diversity_3_outlined, '${plan.families}',
              plan.families == 1 ? 'Family' : 'Families'),
          stat(Icons.people_outline, '${plan.familyMembers}', 'Members'),
          stat(
              Icons.storage_outlined,
              plan.isFree ? '$trialStorageMb MB' : plan.storageLabel,
              plan.isFree ? 'Trial storage' : 'Storage'),
          stat(Icons.verified_user_outlined, '${plan.trustedContacts}',
              'Trusted contacts'),
        ],
      ),
    );
  }
}

// =============================================================================
// Web and wide screens
// =============================================================================

class _WidePlans extends StatefulWidget {
  const _WidePlans({
    required this.status,
    required this.reason,
    required this.atSignup,
    required this.onChoose,
  });

  final PlanStatus? status;
  final String? reason;
  final bool atSignup;
  final ValueChanged<PlanSpec> onChoose;

  @override
  State<_WidePlans> createState() => _WidePlansState();
}

class _WidePlansState extends State<_WidePlans> {
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final sections = _sections();
    final allOpen = _open.length == sections.length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 36),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    _Logo(),
                    Spacer(),
                    Icon(Icons.verified_user_outlined,
                        size: 18, color: _indigo),
                    SizedBox(width: 6),
                    Text('Private by design',
                        style: TextStyle(color: TijoriTheme.muted)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Choose the right plan for your family',
                              style: TextStyle(
                                  fontSize: 34,
                                  height: 1.15,
                                  fontWeight: FontWeight.w800,
                                  color: TijoriTheme.ink)),
                          const SizedBox(height: 10),
                          const Text(
                              'Organise what matters, keep it secure and pass '
                              'it on with confidence. You can upgrade anytime '
                              "as your family's needs grow.",
                              style: TextStyle(
                                  color: TijoriTheme.muted, fontSize: 16)),
                          if (widget.atSignup) ...[
                            const SizedBox(height: 14),
                            const _SignupNote(),
                          ],
                          if (widget.reason != null) ...[
                            const SizedBox(height: 14),
                            _ReasonBanner(widget.reason!),
                          ],
                          if (widget.status?.enforced == true &&
                              !widget.atSignup) ...[
                            const SizedBox(height: 14),
                            _CurrentPlanBanner(widget.status!),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    const SizedBox(width: 380, child: _FamilyArt(height: 190)),
                  ],
                ),
                const SizedBox(height: 22),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final p in plans) ...[
                        Expanded(
                          child: _PlanCard(
                            plan: p,
                            status: widget.status,
                            atSignup: widget.atSignup,
                            onChoose: () => widget.onChoose(p),
                          ),
                        ),
                        if (p != plans.last) const SizedBox(width: 14),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 26),
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: _line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Text('Detailed comparison',
                              style: TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w800)),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: () => setState(() {
                              if (allOpen) {
                                _open.clear();
                              } else {
                                _open.addAll(sections.map((s) => s.title));
                              }
                            }),
                            iconAlignment: IconAlignment.end,
                            icon: Icon(allOpen
                                ? Icons.expand_less
                                : Icons.expand_more),
                            label:
                                Text(allOpen ? 'Collapse all' : 'Expand all'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      for (final s in sections)
                        _ComparisonSection(
                          section: s,
                          open: _open.contains(s.title),
                          onToggle: () => setState(() {
                            if (!_open.remove(s.title)) _open.add(s.title);
                          }),
                        ),
                    ],
                  ),
                ),
                const _BillingPanel(),
                const SizedBox(height: 22),
                const _TrustStrip(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.status,
    required this.atSignup,
    required this.onChoose,
  });

  final PlanSpec plan;
  final PlanStatus? status;
  final bool atSignup;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final featured = plan.id == recommendedPlanId;
    final elsewhere = context.watch<AppState>().planManagedElsewhere;
    final canChoose =
        _canChoose(plan, status, atSignup: atSignup, elsewhere: elsewhere);
    final header = Row(
      children: [
        Icon(plan.icon, color: featured ? Colors.white : _indigo, size: 28),
        const SizedBox(width: 10),
        Expanded(
          child: Text(plan.title,
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: featured ? Colors.white : TijoriTheme.ink)),
        ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: featured ? _indigo : _line, width: featured ? 2 : 1),
        boxShadow: featured
            ? const [
                BoxShadow(
                    color: Color(0x264338CA),
                    blurRadius: 24,
                    offset: Offset(0, 8)),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (featured)
            Container(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
              decoration: const BoxDecoration(
                color: _indigo,
                borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _Badge('Recommended', light: true),
                  const SizedBox(height: 8),
                  header,
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
              child: header,
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (plan.isFree) ...[
                    const _Badge('2 months premium access'),
                    const SizedBox(height: 10),
                  ],
                  Text(plan.tagline,
                      style: const TextStyle(
                          color: TijoriTheme.muted, fontSize: 13.5)),
                  const SizedBox(height: 10),
                  for (final h in plan.highlights) _Check(h),
                  const Spacer(),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: featured
                        ? FilledButton(
                            onPressed: canChoose ? onChoose : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: _indigo,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                            ),
                            child: Text(
                                _cta(plan, status,
                                    atSignup: atSignup, elsewhere: elsewhere),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800)),
                          )
                        : OutlinedButton(
                            onPressed: canChoose ? onChoose : null,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _indigo,
                              side: const BorderSide(color: _indigo),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                            ),
                            child: Text(
                                _cta(plan, status,
                                    atSignup: atSignup, elsewhere: elsewhere),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800)),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ComparisonSection extends StatelessWidget {
  const _ComparisonSection({
    required this.section,
    required this.open,
    required this.onToggle,
  });

  final _Section section;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _line),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(section.icon, color: _indigo),
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 220,
                    child: Text(section.title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 15.5)),
                  ),
                  Expanded(
                    child: Text(section.subtitle,
                        style: const TextStyle(color: TijoriTheme.muted)),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more,
                      color: _indigo),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Table(
                columnWidths: const {0: FlexColumnWidth(1.4)},
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  TableRow(
                    children: [
                      const SizedBox(),
                      for (final p in plans)
                        _Cell(p.isFree ? 'Free' : p.name, bold: true),
                    ],
                  ),
                  for (final row in section.rows)
                    TableRow(
                      decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: _line))),
                      children: [
                        _Cell(row.label),
                        for (final p in plans) _Cell(row.value(p)),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell(this.text, {this.bold = false});

  final String text;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Text(text,
            style: TextStyle(
                fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                fontSize: 13.5,
                color: text == 'No' ? TijoriTheme.muted : TijoriTheme.ink)),
      );
}

class _TrustStrip extends StatelessWidget {
  const _TrustStrip();

  @override
  Widget build(BuildContext context) {
    Widget item(IconData icon, String title, String text) => Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: _indigo, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(text,
                        style: const TextStyle(
                            color: TijoriTheme.muted, fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F3FB),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          item(
              Icons.shield_outlined,
              'Encrypted on device',
              'Your information stays private with zero-knowledge '
                  'encryption.'),
          const SizedBox(width: 20),
          item(Icons.groups_outlined, 'Selective sharing',
              'You decide who can see what.'),
          const SizedBox(width: 20),
          item(Icons.block, 'No ads or data selling',
              'Your data is never used for advertising or sold.'),
        ],
      ),
    );
  }
}

// =============================================================================
// Comparison content
// =============================================================================

class _Row {
  const _Row(this.label, this.value);

  final String label;
  final String Function(PlanSpec) value;
}

class _Section {
  const _Section(this.icon, this.title, this.subtitle, this.rows);

  final IconData icon;
  final String title;
  final String subtitle;
  final List<_Row> rows;
}

String _yes(bool on) => on ? 'Yes' : 'No';

/// Free's features that work only during the trial.
String _trialOr(PlanSpec p, String value) =>
    p.isFree ? 'During the trial' : value;

List<_Section> _sections() => [
      _Section(Icons.people_outline, 'Family',
          'Number of families, family members and trusted contacts', [
        _Row('Families', (p) => '${p.families}'),
        _Row('Family members', (p) => '${p.familyMembers}'),
        _Row('Trusted contacts', (p) => '${p.trustedContacts}'),
      ]),
      _Section(Icons.grid_view_outlined, 'Records & categories',
          'What you can organise', [
        _Row('Categories', (p) => p.categoriesLabel),
        _Row(
            'Records per category',
            (p) => p.recordsPerCategory == null
                ? 'Unlimited'
                : '${p.recordsPerCategory} (after the trial)'),
      ]),
      _Section(Icons.verified_user_outlined, 'Privacy & sharing',
          'Selective sharing, family member access and data control', [
        _Row('Encrypted on your device', (p) => 'Yes'),
        _Row('Selective sharing', (p) => _trialOr(p, 'Yes')),
        _Row('Family member filtering', (p) => _trialOr(p, 'Yes')),
      ]),
      _Section(Icons.star_border, 'Smart tools',
          'Tags, reminders, voice entries, search, family map and linking', [
        _Row(
            'Tags per category',
            (p) => p.isFree
                ? 'During the trial'
                : p.tagsPerCategory == 0
                    ? 'No'
                    : '${p.tagsPerCategory}'),
        _Row('Reminders per category',
            (p) => p.isFree ? 'During the trial' : '${p.remindersPerCategory}'),
        _Row('Voice entries', (p) => _trialOr(p, _yes(p.voice))),
        _Row('Search', (p) => _yes(p.search)),
        _Row('Family map', (p) => 'Yes'),
        _Row('Linking related records', (p) => p.linkLabel),
      ]),
      _Section(Icons.storage_outlined, 'Storage & documents',
          'Document upload, storage limits and PDF export', [
        _Row('Document upload',
            (p) => p.isFree ? 'During the trial' : _yes(p.storageMb > 0)),
        _Row(
            'Storage',
            (p) => p.isFree
                ? '$trialStorageMb MB during the trial'
                : p.storageLabel),
        _Row('Print PDF', (p) => _yes(p.printPdf)),
      ]),
    ];

List<_Row> _comparisonRows() => [for (final s in _sections()) ...s.rows];

// =============================================================================
// Small pieces
// =============================================================================

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) => const Text.rich(
        TextSpan(
          style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
          children: [
            TextSpan(text: 'tijori', style: TextStyle(color: TijoriTheme.ink)),
            TextSpan(text: '.ai', style: TextStyle(color: _indigo)),
          ],
        ),
      );
}

/// The family photo at the top of the Plans page (Tijori holds the rights).
/// Decoration only: screen readers skip it, the page's text says it all.
class _FamilyArt extends StatelessWidget {
  const _FamilyArt({required this.height});

  static const asset = 'assets/images/plans_family.png';

  final double height;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: height,
          color: const Color(0xFFEEF0FF),
          child: Image.asset(
            asset,
            key: const ValueKey('plans-family-photo'),
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, {this.light = false});

  final String text;
  final bool light;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: light ? Colors.white : _indigoSoft,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text,
            style: const TextStyle(
                color: _indigo, fontWeight: FontWeight.w800, fontSize: 12)),
      );
}

class _Check extends StatelessWidget {
  const _Check(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.check, color: _indigo, size: 18),
            const SizedBox(width: 10),
            Expanded(
                child: Text(text,
                    style: const TextStyle(fontSize: 13.5, height: 1.35))),
          ],
        ),
      );
}

class _KeyValue extends StatelessWidget {
  const _KeyValue(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(label,
                  style:
                      const TextStyle(color: TijoriTheme.muted, fontSize: 13)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(value,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13)),
            ),
          ],
        ),
      );
}

const _continueTrial = 'Continue with free trial';

/// At sign-up: the trial has already started, so choosing now is optional.
class _SignupNote extends StatelessWidget {
  const _SignupNote();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _indigoSoft,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          children: [
            Icon(Icons.celebration_outlined, color: _indigo),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                  'Your account is ready and your 2-month free trial has '
                  'started. Choose a plan now, or continue with the free '
                  'trial and decide before it ends.'),
            ),
          ],
        ),
      );
}

class _ReasonBanner extends StatelessWidget {
  const _ReasonBanner(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF8E6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFF1D58A)),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline, color: Color(0xFF8A5A00)),
            const SizedBox(width: 10),
            Expanded(child: Text(text)),
          ],
        ),
      );
}

class _CurrentPlanBanner extends StatelessWidget {
  const _CurrentPlanBanner(this.status);

  final PlanStatus status;

  @override
  Widget build(BuildContext context) {
    final ends = status.endsAt;
    final until = ends == null
        ? ''
        : status.isTrial
            ? ' · trial ends ${_date(ends)}'
            : status.isStorePlan && status.autoRenewing == true
                ? ' · renews ${_date(ends)}'
                : ' · until ${_date(ends)}';
    final line = Text('Your plan: ${status.label}$until',
        style: const TextStyle(fontWeight: FontWeight.w700, color: _indigo));
    if (!status.isStorePlan) return line;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        line,
        const SizedBox(height: 10),
        _StoreNote(status),
      ],
    );
  }
}

/// Where a plan bought in a store is managed (ADR-018 phase 5): bought on
/// this iPhone, shared through Apple Family Sharing, or bought in the other
/// store (changed there, so nobody pays twice).
class _StoreNote extends StatelessWidget {
  const _StoreNote(this.status);

  final PlanStatus status;

  static const _muted = TextStyle(color: TijoriTheme.muted, fontSize: 13);

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final elsewhere = state.planManagedElsewhere;
    final onIphone = state.billing?.isApple == true;
    final List<Widget> children;
    if (status.isAppleShare) {
      children = const [
        _Chip('Shared with you · Apple Family Sharing', green: true),
        SizedBox(height: 8),
        Text(
            'The person in your Apple family group who bought it manages the '
            'subscription. Your records stay private to you.',
            style: _muted),
        SizedBox(height: 4),
        Text(
            'If it stops being shared with you, your plan ends and anything '
            'beyond the Free plan becomes view-only for 30 days.',
            style: _muted),
      ];
    } else if (status.isApple && onIphone) {
      children = [
        Wrap(spacing: 6, runSpacing: 6, children: [
          const _Chip('Bought on iPhone · App Store'),
          if (status.autoRenewing == true) const _Chip('Renews automatically'),
        ]),
        const SizedBox(height: 8),
        const Text('Works on all your devices, including Android and the web.',
            style: _muted),
      ];
    } else if (elsewhere == PlanStore.apple ||
        (status.isApple && state.billing == null)) {
      children = const [
        _ManagedTitle(Icons.phone_iphone, 'Managed by Apple'),
        SizedBox(height: 6),
        Text(
            'Your plan was bought on iPhone, so Apple manages it. To change or '
            "cancel it, use your iPhone: Settings → your name → Subscriptions."),
        SizedBox(height: 4),
        Text('Your plan works here too, with everything it includes.',
            style: _muted),
      ];
    } else if (elsewhere == PlanStore.play) {
      children = const [
        _ManagedTitle(Icons.shop_outlined, 'Managed by Google Play'),
        SizedBox(height: 6),
        Text(
            'Your plan was bought in the Android app, so Google Play manages '
            'it. To change or cancel it, use Google Play on your Android '
            'phone.'),
        SizedBox(height: 4),
        Text('Your plan works here too, with everything it includes.',
            style: _muted),
      ];
    } else {
      return const SizedBox.shrink();
    }
    return Container(
      key: const ValueKey('plan-store-note'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC7CCF5)),
      ),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }
}

class _ManagedTitle extends StatelessWidget {
  const _ManagedTitle(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 20, color: _indigo),
        const SizedBox(width: 8),
        Flexible(
          child: Text(text,
              style:
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
      ]);
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {this.green = false});

  final String text;
  final bool green;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: green ? const Color(0xFFE8F6EF) : _indigoSoft,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: green ? const Color(0xFF14532D) : const Color(0xFF312E81))),
      );
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// In the apps: what the store is doing, and Restore purchases / Manage
/// subscription. On iPhone also the subscription terms and links Apple
/// requires (ADR-018 phase 5). Nothing on the web.
class _BillingPanel extends StatelessWidget {
  const _BillingPanel({this.planId});

  /// The plan picked on the phone layout, for its price in the terms.
  final String? planId;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final billing = state.billing;
    if (billing == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: billing,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (billing.busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: LinearProgressIndicator(),
            ),
          if (billing.message != null) ...[
            const SizedBox(height: 8),
            _ReasonBanner(billing.message!),
          ],
          if (state.sellsThroughApple) ...[
            const SizedBox(height: 10),
            _AppleTerms(planId: planId),
          ],
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              TextButton(
                onPressed: billing.busy ? null : billing.restore,
                child: const Text('Restore purchases'),
              ),
              TextButton(
                onPressed: () => _showManageSubscription(context),
                child: const Text('Manage subscription'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The subscription text Apple requires under the plan buttons, with links
/// to the Terms of Use (Apple's Standard EULA) and the Privacy Policy.
class _AppleTerms extends StatelessWidget {
  const _AppleTerms({this.planId});

  final String? planId;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final plan = planId == null ? null : planById(planId);
    final price = plan == null || plan.isFree
        ? null
        : state.billing?.priceFor(plan.id) ?? plan.priceLabel;
    final charge = price == null
        ? 'Charged to your Apple Account when you confirm your purchase.'
        : '$price a year, charged to your Apple Account when you confirm '
            'your purchase.';
    return Column(
      key: const ValueKey('apple-terms'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _indigoSoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
              'Yearly subscription. $charge It renews automatically each '
              'year unless you turn off auto-renewal at least 24 hours before '
              'the end of the current year. You can manage or cancel it in '
              "your iPhone's Settings → your name → Subscriptions. A plan can "
              'be shared with your Apple family group.',
              style: const TextStyle(fontSize: 12.5, height: 1.45)),
        ),
        const SizedBox(height: 4),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(
              onPressed: () => unawaited(_openTerms(context)),
              child: const Text('Terms of Use'),
            ),
            const Text('·', style: TextStyle(color: TijoriTheme.muted)),
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const PrivacyPolicyScreen())),
              child: const Text('Privacy Policy'),
            ),
          ],
        ),
      ],
    );
  }

  static Future<void> _openTerms(BuildContext context) async {
    if (await openAppleTerms() || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Terms of Use'),
        content: const Text(
            "Plans bought on iPhone follow Apple's Standard Licensed "
            'Application End User License Agreement (EULA), published on '
            "Apple's website under Legal → Licensed Application End User "
            'License Agreement.'),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }
}

/// Cancelling and changing payment happen in the store, not in Tijori. On
/// iPhone, Apple's own Subscriptions page opens; elsewhere the steps.
Future<void> _showManageSubscription(BuildContext context) async {
  final state = context.read<AppState>();
  final plan = state.accountPlan;
  final billing = state.billing;
  final applePlan = plan != null && plan.isApple && plan.isStorePlan;
  final playPlan = plan != null && plan.isPlay && plan.isStorePlan;
  if (billing != null && billing.isApple && !playPlan) {
    if (await billing.openManageSubscriptions()) return;
  }
  if (!context.mounted) return;
  final String text;
  if (billing?.isApple == true && !playPlan) {
    text = "Subscriptions are managed in your iPhone's Settings: tap your "
        'name, then Subscriptions → Tijori.ai.';
  } else if (applePlan) {
    text = 'Your plan was bought on iPhone, through the App Store. Manage it '
        'on your iPhone: Settings → your name → Subscriptions → Tijori.ai.';
  } else {
    text = 'Subscriptions are managed in Google Play: open the Play Store, '
        'tap your profile picture, then Payments & subscriptions → '
        'Subscriptions → Tijori.ai.';
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Manage your subscription'),
      content: Text('$text\n\n'
          'If you cancel, your plan keeps working until the end of the year '
          "you've paid for."),
      actions: [
        FilledButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
      ],
    ),
  );
}

class _PrivateLine extends StatelessWidget {
  const _PrivateLine();

  @override
  Widget build(BuildContext context) => const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.verified_user_outlined, size: 16, color: _indigo),
          SizedBox(width: 6),
          Flexible(
            child: Text('Private by design · Encrypted on your device',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5)),
          ),
        ],
      );
}

/// Shown when a plan's limit stops something (ADR-018): the server's
/// reason and a way to see the plans.
Future<void> showUpgradeSheet(BuildContext context, String message) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.workspace_premium_outlined,
                color: _indigo, size: 36),
            const SizedBox(height: 10),
            const Text('Upgrade your plan',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: TijoriTheme.muted)),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => PlansScreen(reason: message)));
              },
              style: FilledButton.styleFrom(
                backgroundColor: _indigo,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: const Text('See plans',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Not now')),
          ],
        ),
      ),
    ),
  );
}
