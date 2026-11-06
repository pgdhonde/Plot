import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/features.dart';
import '../core/readiness.dart';
import '../theme.dart';
import 'record_form.dart';

// =============================================================================
// Pieces of the guided "add a record" flow: one question per step, a live
// readiness meter, friendly tips and a small celebration at the end. The aim
// is that adding a record feels like preparing the family, not data entry.
// =============================================================================

/// Why a category matters, in one line, shown when the flow starts.
const _why = {
  'property': 'If something happens, your family will know what you own '
      'and where the papers are.',
  'insurance': 'A claim is only as good as the details your family can find '
      'in a hurry.',
  'vehicles': 'Renewals, keys, the mechanic — the small things that get lost.',
  'investments': 'Unclaimed investments are often ones nobody knew existed.',
  'bank': 'With the bank, branch and nominee noted, your family can act.',
  'savings': 'Deposits mature quietly. Make sure someone knows they exist.',
  'loans': 'Your family should know what is owed, to whom, and how it is '
      'repaid.',
  'crypto': 'Without a recovery plan, crypto can be lost forever.',
  'jewellery': 'What it is, where it is kept, and what it is worth.',
  'collectibles': 'Provenance and value, written down while you remember.',
  'companies': 'Who holds the authority if you are not there?',
  'legal': 'Originals, copies and who keeps them — in one place.',
  'evidence': 'Dates, parties and lawyers, so nothing is missed.',
  'wills': 'Your wishes, and where your family will find them.',
  'contacts': 'The people your family should call first.',
  'relatives': 'Who can help, and how to reach them.',
  'friends': 'Your trusted circle, for when it matters.',
  'caution': 'Quietly note who to be careful with, and why.',
  'providers': 'The professionals who already know your affairs.',
  'health': 'Doctors, reports and instructions, ready for a caregiver.',
  'history': 'A medical history saves time when every minute counts.',
  'emergency': 'What to do first, and whom to call.',
  'pets': 'Who looks after them, and how.',
  'secrets': 'Private wishes, for the right person at the right time.',
  'digital': 'Accounts and devices your family can recover or close.',
  'recipes': 'Family recipes, kept for the next generation.',
  'tax': 'Filings and refunds your family can follow up.',
  'ids': 'Where every ID is, and when it expires.',
  'vault': 'Every important paper, findable.',
  'education': 'Fees, dates and contacts for each student.',
  'career': 'PF, gratuity and HR contacts your family may need.',
  'utilities': 'Bills that keep the house running, on autopilot.',
};

String whyItMatters(String categoryId) =>
    _why[categoryId] ?? 'Every detail you add helps your family act calmly.';

/// A question and a tip for one group of fields.
(String, String) stepQuestion(String groupTitle) => switch (groupTitle) {
      'Key details' => (
          'What identifies it?',
          'Names and numbers your family would be asked for.'
        ),
      'Amounts' => (
          'The money side',
          'Rough figures are fine — you can '
              'update them any time.'
        ),
      'Dates & renewals' => (
          'Important dates',
          'We can remind you before each of these.'
        ),
      'People & contacts' => (
          'Who is involved?',
          'Who should your family call, and who benefits?'
        ),
      'Where to find it' => (
          'Where would someone find it?',
          'Addresses, lockers, branches — wherever it lives.'
        ),
      'Notes' => (
          'Anything your family should know?',
          'Write it as if you were explaining it to them.'
        ),
      _ => ('A few details', 'Fill in what you know — skip the rest.'),
    };

/// Readiness of a record being added, from the fields typed so far.
/// Link checks (e.g. "property papers") can only be met after saving.
class LiveReadiness {
  LiveReadiness(this.checks, Map<String, TextEditingController> controllers)
      : _filled = {
          for (final e in controllers.entries)
            if (e.value.text.trim().isNotEmpty) e.key.toLowerCase(),
        };

  final List<ReadinessCheck> checks;
  final Set<String> _filled;

  bool done(ReadinessCheck c) =>
      !c.isLink && c.fields.any((f) => _filled.contains(f.toLowerCase()));

  int get score {
    final total = checks.fold<int>(0, (s, c) => s + c.weight);
    if (total == 0) return 0;
    final got = checks.where(done).fold<int>(0, (s, c) => s + c.weight);
    return (got * 100 / total).round();
  }

  /// Field names that count towards readiness.
  Set<String> get countingFields => {
        for (final c in checks)
          for (final f in c.fields) f,
      };

  /// What is still missing, most important first.
  List<ReadinessCheck> get missing => [
        for (final c in checks)
          if (!done(c)) c,
      ]..sort((a, b) => b.weight.compareTo(a.weight));
}

/// "Good start", "Looking solid"… for a readiness score.
String encouragement(int score) {
  if (score >= 100) return 'Your family is fully prepared for this one';
  if (score >= 70) return 'Looking solid — just a little more';
  if (score >= 35) return 'Good progress — keep going';
  if (score > 0) return 'Good start';
  return 'Every detail you add helps your family';
}

/// A ring that fills with the score.
class ReadinessRing extends StatelessWidget {
  const ReadinessRing({super.key, required this.score, this.size = 56});

  final int score;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = score >= 70
        ? const Color(0xFF1E8E3E)
        : score >= 35
            ? ClassicTheme.accent
            : const Color(0xFFE08A1E);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: score / 100),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: math.max(value, 0.02),
                strokeWidth: size / 9,
                backgroundColor: ClassicTheme.line,
                color: color,
                strokeCap: StrokeCap.round,
              ),
            ),
            Text(
              '${(value * 100).round()}%',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: size / 4.2,
                color: ClassicTheme.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The sticky strip at the top of the guided flow: readiness and progress.
class GuidedProgressHeader extends StatelessWidget {
  const GuidedProgressHeader({
    super.key,
    required this.score,
    required this.step,
    required this.steps,
  });

  final int score;
  final int step;
  final int steps;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            if (readinessEnabled) ...[
              ReadinessRing(score: score),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (readinessEnabled) AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: Text(
                      encouragement(score),
                      key: ValueKey(encouragement(score)),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: ClassicTheme.ink,
                      ),
                    ),
                  ),
                  if (readinessEnabled) const SizedBox(height: 8),
                  Row(
                    children: [
                      for (var i = 0; i < steps; i++)
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            height: 5,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: i <= step
                                  ? ClassicTheme.accent
                                  : ClassicTheme.line,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Step ${step + 1} of $steps',
                    style: const TextStyle(
                        color: ClassicTheme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The question at the top of a step.
class StepQuestion extends StatelessWidget {
  const StepQuestion({
    super.key,
    required this.icon,
    required this.question,
    required this.tip,
  });

  final IconData icon;
  final String question;
  final String tip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFFEEF4FD),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: ClassicTheme.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  question,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: ClassicTheme.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(tip,
                    style: const TextStyle(
                        color: ClassicTheme.muted, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A field in the guided flow; a star marks those that count for readiness.
class GuidedField extends StatelessWidget {
  const GuidedField({
    super.key,
    required this.field,
    required this.controller,
    required this.onFill,
    required this.counts,
    this.note,
    this.enabled = true,
  });

  final String field;
  final TextEditingController controller;
  final void Function(Map<String, String> values) onFill;
  final bool counts;
  final String? note;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        RecordFieldInput(
          field: field,
          controller: controller,
          onFill: onFill,
          note: note,
          enabled: enabled,
        ),
        if (counts && readinessEnabled)
          Positioned(
            right: 6,
            top: -7,
            child: Tooltip(
              message: 'Counts towards readiness',
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF4D6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.star_rounded,
                        size: 12, color: Color(0xFF9A6B00)),
                    SizedBox(width: 2),
                    Text('readiness',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF9A6B00))),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Shown after saving: the score, and what to add later. Returns when the
/// user taps Done. [headline] replaces "… is saved" (e.g. after an edit).
Future<void> showSavedCelebration(
  BuildContext context, {
  required String name,
  required int score,
  required List<String> later,
  String? headline,
}) =>
    // All about the score: skipped while readiness is switched off.
    !readinessEnabled
        ? Future<void>.value()
        : showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.6, end: 1),
                duration: const Duration(milliseconds: 500),
                curve: Curves.elasticOut,
                builder: (_, s, child) =>
                    Transform.scale(scale: s, child: child),
                child: ReadinessRing(score: score, size: 96),
              ),
              const SizedBox(height: 14),
              Text(
                headline ?? '$name is saved',
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              const Text(
                'Encrypted on this device. Only you — and whoever you share '
                'it with — can read it.',
                textAlign: TextAlign.center,
                style: TextStyle(color: ClassicTheme.muted),
              ),
              if (later.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Add later to reach 100%',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in later.take(5))
                      Chip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: Text(item),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
