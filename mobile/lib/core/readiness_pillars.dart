import 'package:flutter/material.dart';

import 'readiness.dart';

/// The four questions readiness answers, as in the family prototype:
/// can someone find it, prove it, act on it with the right roles, and
/// knows what to do next.
enum ReadinessPillar {
  discoverable(
    'Discoverable',
    'Can someone find it?',
    'Where it is, who holds it, and the names someone would need to look it '
        'up.',
    Icons.travel_explore,
  ),
  provable(
    'Provable',
    'Are documents ready?',
    'References, papers and receipts that prove it exists and is yours.',
    Icons.verified_outlined,
  ),
  protected(
    'Protected',
    'Are roles and nominees checked?',
    'Nominees, heirs, executors and cover — who can act, and what is '
        'insured.',
    Icons.shield_outlined,
  ),
  actionable(
    'Actionable',
    'Are deadlines and helpers clear?',
    'Renewals, due dates, maturity and the people to call.',
    Icons.event_available_outlined,
  );

  const ReadinessPillar(this.title, this.question, this.detail, this.icon);

  final String title;
  final String question;
  final String detail;
  final IconData icon;
}

/// Which pillar a readiness check belongs to, judged from its label (labels
/// are fixed app text, never user data).
ReadinessPillar pillarOf(ReadinessCheck check) {
  final l = check.label.toLowerCase();
  bool any(List<String> words) => words.any(l.contains);
  if (any(['nominee', 'heir', 'succession', 'executor', 'coordinator',
    'insurance', 'cover', 'insured person'])) {
    return ReadinessPillar.protected;
  }
  if (any(['date', 'renewal', 'expiry', 'due', 'maturity', 'review',
    'service', 'emergency', 'contact', 'agent', 'adviser', 'keys', 'emi'])) {
    return ReadinessPillar.actionable;
  }
  if (any(['papers', 'receipt', 'reference', 'number', 'folio', 'ifsc',
    '(rc)', 'document', 'original', 'signed', 'proof'])) {
    return ReadinessPillar.provable;
  }
  return ReadinessPillar.discoverable;
}

class PillarStats {
  const PillarStats(this.done, this.total, this.doneWeight, this.totalWeight);

  /// Number of checks satisfied / counted.
  final int done;
  final int total;
  final int doneWeight;
  final int totalWeight;

  int get gaps => total - done;
  int get score =>
      totalWeight == 0 ? 0 : (doneWeight * 100 / totalWeight).round();
}

/// Weight of the account-wide "app lock on" check in Protected (ADR-009).
const appLockWeight = 20;

/// Weight of each confirmed family member in Protected (ADR-007).
const familyConfirmWeight = 10;

/// Pillar scores across [records]. [appLockOn], when known, adds the
/// account-wide app-lock check to Protected; [familyConfirmed] (done, total)
/// adds one check per family member on Tijori.
Map<ReadinessPillar, PillarStats> pillarStats(List<RecordReadiness> records,
    {bool? appLockOn, (int, int)? familyConfirmed}) {
  final out = <ReadinessPillar, PillarStats>{};
  for (final p in ReadinessPillar.values) {
    var done = 0, total = 0, dw = 0, tw = 0;
    for (final r in records) {
      for (final c in r.results) {
        if (pillarOf(c.check) != p) continue;
        total++;
        tw += c.check.weight;
        if (c.done) {
          done++;
          dw += c.check.weight;
        }
      }
    }
    if (p == ReadinessPillar.protected && appLockOn != null) {
      total++;
      tw += appLockWeight;
      if (appLockOn) {
        done++;
        dw += appLockWeight;
      }
    }
    if (p == ReadinessPillar.protected && familyConfirmed != null) {
      final (confirmed, people) = familyConfirmed;
      total += people;
      tw += people * familyConfirmWeight;
      done += confirmed;
      dw += confirmed * familyConfirmWeight;
    }
    out[p] = PillarStats(done, total, dw, tw);
  }
  return out;
}
