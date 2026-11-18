import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/models.dart';
import 'features.dart';

/// Someone the user looks after or plans for.
class PlanMember {
  const PlanMember(this.id, this.label, this.icon, {this.belongsTo});

  final String id;
  final String label;
  final IconData icon;

  /// What "Whose is it?" says for their things.
  final String? belongsTo;
}

/// Something a family may have.
class PlanAsset {
  const PlanAsset(this.id, this.label, this.icon);

  final String id;
  final String label;
  final IconData icon;
}

const planMembers = [
  PlanMember('spouse', 'Spouse / partner', Icons.favorite_outline,
      belongsTo: 'Spouse'),
  PlanMember('children', 'Children', Icons.child_care_outlined,
      belongsTo: 'Child'),
  PlanMember('parents', 'Parents', Icons.elderly_outlined,
      belongsTo: 'Parents'),
  PlanMember('inlaws', 'In-laws', Icons.people_outline, belongsTo: 'In-laws'),
  PlanMember('siblings', 'Brothers / sisters', Icons.diversity_3_outlined),
  PlanMember('grandparents', 'Grandparents', Icons.elderly_woman_outlined,
      belongsTo: 'Grandparents'),
  PlanMember('pets', 'Pets', Icons.pets_outlined),
];

const planAssets = [
  PlanAsset('home', 'Home or land', Icons.home_outlined),
  PlanAsset('bank', 'Bank accounts', Icons.account_balance_outlined),
  PlanAsset('health', 'Health insurance', Icons.health_and_safety_outlined),
  PlanAsset('life', 'Life insurance', Icons.shield_outlined),
  PlanAsset('vehicle', 'Car or bike', Icons.directions_car_outlined),
  PlanAsset('investments', 'Mutual funds / shares', Icons.trending_up),
  PlanAsset('deposits', 'FDs, PPF, PF', Icons.savings_outlined),
  PlanAsset('loans', 'Loans or EMIs', Icons.request_quote_outlined),
  PlanAsset('gold', 'Gold & jewellery', Icons.diamond_outlined),
  PlanAsset('will', 'A will', Icons.history_edu_outlined),
  PlanAsset('business', 'A business', Icons.business_center_outlined),
  PlanAsset('crypto', 'Crypto', Icons.currency_bitcoin),
];

/// One thing to add, suggested from the setup answers.
class PlanItem {
  const PlanItem({
    required this.id,
    required this.title,
    required this.why,
    required this.categoryId,
    required this.icon,
    this.subtype,
    this.belongsTo,
    this.group = 'For you & your home',
  });

  final String id;
  final String title;
  final String why;
  final String categoryId;
  final String? subtype;
  final IconData icon;

  /// Pre-fills "Whose is it?" (e.g. Parents).
  final String? belongsTo;

  /// Heading it is listed under.
  final String group;
}

/// The user's setup answers for one family, and their progress.
class FamilyPlan {
  FamilyPlan({
    Set<String>? members,
    Set<String>? assets,
    Set<String>? completed,
    Set<String>? skipped,
    this.answered = false,
  })  : members = members ?? {},
        assets = assets ?? {},
        completed = completed ?? {},
        skipped = skipped ?? {};

  final Set<String> members;
  final Set<String> assets;

  /// Items saved from the plan.
  final Set<String> completed;

  /// Items the user said don't apply.
  final Set<String> skipped;

  /// Whether setup was finished (or deliberately skipped).
  bool answered;

  String encode() => jsonEncode({
        'members': members.toList(),
        'assets': assets.toList(),
        'completed': completed.toList(),
        'skipped': skipped.toList(),
        'answered': answered,
      });

  static FamilyPlan decode(String? json) {
    if (json == null) return FamilyPlan();
    try {
      final j = jsonDecode(json) as Map<String, dynamic>;
      Set<String> set(String k) => {...(j[k] as List? ?? const []).cast()};
      return FamilyPlan(
        members: set('members'),
        assets: set('assets'),
        completed: set('completed'),
        skipped: set('skipped'),
        answered: j['answered'] == true,
      );
    } catch (_) {
      return FamilyPlan();
    }
  }

  /// What to add, in a sensible order, from the answers.
  List<PlanItem> get items {
    final out = <PlanItem>[
      const PlanItem(
        id: 'emergency',
        title: 'Emergency contacts',
        why: 'Who should be called first if something happens to you.',
        categoryId: 'contacts',
        subtype: 'Emergency contact',
        icon: Icons.contact_phone_outlined,
      ),
    ];
    void add(PlanItem item) => out.add(item);

    if (assets.contains('home')) {
      add(const PlanItem(
        id: 'home',
        title: 'Your home or land',
        why: 'Usually the most valuable thing a family owns — and the '
            'hardest to trace without its papers.',
        categoryId: 'property',
        icon: Icons.home_outlined,
      ));
    }
    if (assets.contains('bank')) {
      add(const PlanItem(
        id: 'bank',
        title: 'Bank accounts',
        why: 'So your family knows which banks hold your money.',
        categoryId: 'bank',
        icon: Icons.account_balance_outlined,
      ));
    }
    if (assets.contains('health')) {
      add(const PlanItem(
        id: 'health',
        title: 'Health insurance',
        why: 'The policy number and helpline save time in a hospital '
            'emergency.',
        categoryId: 'insurance',
        subtype: 'Health',
        icon: Icons.health_and_safety_outlined,
      ));
    }
    if (assets.contains('life')) {
      add(const PlanItem(
        id: 'life',
        title: 'Life insurance',
        why: 'Nominees can only claim a policy they know exists.',
        categoryId: 'insurance',
        subtype: 'Life',
        icon: Icons.shield_outlined,
      ));
    }
    if (assets.contains('vehicle')) {
      add(const PlanItem(
        id: 'vehicle',
        title: 'Car or bike',
        why: 'Registration, insurance renewal and service dates in one place.',
        categoryId: 'vehicles',
        icon: Icons.directions_car_outlined,
      ));
    }
    if (assets.contains('investments')) {
      add(const PlanItem(
        id: 'investments',
        title: 'Mutual funds & shares',
        why: 'Folios and demat accounts are easy to forget and slow to claim.',
        categoryId: 'investments',
        icon: Icons.trending_up,
      ));
    }
    if (assets.contains('deposits')) {
      add(const PlanItem(
        id: 'deposits',
        title: 'FDs, PPF & PF',
        why: 'Maturity dates and nominees for your safe savings.',
        categoryId: 'savings',
        icon: Icons.savings_outlined,
      ));
    }
    if (assets.contains('loans')) {
      add(const PlanItem(
        id: 'loans',
        title: 'Loans & EMIs',
        why: 'So nobody in the family is surprised by an EMI.',
        categoryId: 'loans',
        icon: Icons.request_quote_outlined,
      ));
    }
    if (assets.contains('gold')) {
      add(const PlanItem(
        id: 'gold',
        title: 'Gold & jewellery',
        why: 'What there is and where it is kept — a locker, at home…',
        categoryId: 'jewellery',
        icon: Icons.diamond_outlined,
      ));
    }
    if (assets.contains('will')) {
      add(const PlanItem(
        id: 'will',
        title: 'Your will',
        why: 'Where the original is kept and who the executor is.',
        categoryId: 'wills',
        subtype: 'Will',
        icon: Icons.history_edu_outlined,
      ));
    }
    if (assets.contains('business')) {
      add(const PlanItem(
        id: 'business',
        title: 'Your business',
        why: 'Ownership, partners and who to call to keep it running.',
        categoryId: 'companies',
        icon: Icons.business_center_outlined,
      ));
    }
    if (assets.contains('crypto')) {
      add(const PlanItem(
        id: 'crypto',
        title: 'Crypto',
        why: 'Without access instructions, crypto is lost for good.',
        categoryId: 'crypto',
        icon: Icons.currency_bitcoin,
      ));
    }

    if (members.contains('spouse')) {
      add(const PlanItem(
        id: 'spouse_insurance',
        title: "Your spouse's insurance",
        why: 'Policies in their name, so either of you can find them.',
        categoryId: 'insurance',
        belongsTo: 'Spouse',
        icon: Icons.favorite_outline,
        group: 'For your spouse',
      ));
      if (assets.contains('bank')) {
        add(const PlanItem(
          id: 'spouse_bank',
          title: "Your spouse's bank accounts",
          why: 'Accounts in their name or held jointly.',
          categoryId: 'bank',
          belongsTo: 'Spouse',
          icon: Icons.account_balance_outlined,
          group: 'For your spouse',
        ));
      }
    }
    if (members.contains('children')) {
      add(const PlanItem(
        id: 'children_health',
        title: "Children's health records",
        why: 'Vaccinations, allergies and their doctor — handy for '
            'grandparents and school.',
        categoryId: 'health',
        belongsTo: 'Child',
        icon: Icons.vaccines_outlined,
        group: 'For your children',
      ));
      add(const PlanItem(
        id: 'children_savings',
        title: "Children's savings & policies",
        why: 'Sukanya, PPF, child plans or education funds in their name.',
        categoryId: 'savings',
        subtype: 'Small savings',
        belongsTo: 'Child',
        icon: Icons.school_outlined,
        group: 'For your children',
      ));
      add(const PlanItem(
        id: 'guardian',
        title: 'Who looks after the children',
        why: 'Your wishes for guardianship if you are not around.',
        categoryId: 'wills',
        subtype: 'Handover instructions',
        icon: Icons.family_restroom_outlined,
        group: 'For your children',
      ));
    }
    for (final (id, who, label) in const [
      ('parents', 'Parents', 'your parents'),
      ('inlaws', 'In-laws', 'your in-laws'),
      ('grandparents', 'Grandparents', 'your grandparents'),
    ]) {
      if (!members.contains(id)) continue;
      final group = 'For $label';
      add(PlanItem(
        id: '${id}_health_insurance',
        title: "${_cap(label.substring(5))}' health insurance",
        why: 'Hospital stays are where this is needed most — and in a hurry.',
        categoryId: 'insurance',
        subtype: 'Health',
        belongsTo: who,
        icon: Icons.health_and_safety_outlined,
        group: group,
      ));
      add(PlanItem(
        id: '${id}_doctor',
        title: "${_cap(label.substring(5))}' doctor & medicines",
        why: 'Conditions, regular medicines and the doctor who knows them.',
        categoryId: 'history',
        belongsTo: who,
        icon: Icons.medication_outlined,
        group: group,
      ));
      if (id == 'parents') {
        add(PlanItem(
          id: 'parents_bank',
          title: "Parents' bank accounts & pension",
          why: 'Help them — and you — keep track as they get older.',
          categoryId: 'bank',
          belongsTo: who,
          icon: Icons.account_balance_outlined,
          group: group,
        ));
      }
    }
    if (members.contains('siblings')) {
      add(const PlanItem(
        id: 'siblings',
        title: 'Brothers & sisters',
        why: 'Their contact details for family decisions.',
        categoryId: 'relatives',
        subtype: 'Siblings',
        icon: Icons.diversity_3_outlined,
        group: 'Family contacts',
      ));
    }
    if (members.contains('pets')) {
      add(const PlanItem(
        id: 'pets',
        title: 'Your pets',
        why: 'Vet, vaccinations and who can look after them.',
        categoryId: 'pets',
        icon: Icons.pets_outlined,
        group: 'Family contacts',
      ));
    }
    return out;
  }

  /// Done when saved from the plan, or — for your own things — when you
  /// already have a matching record.
  bool isDone(PlanItem item, List<Record> records) {
    if (completed.contains(item.id)) return true;
    if (item.belongsTo != null) return false;
    return records.any((r) =>
        shownCategory(r.category) == shownCategory(item.categoryId) &&
        (item.subtype == null || r.subtype == item.subtype));
  }

  /// Items still to do (not done, not skipped), in order.
  List<PlanItem> remaining(List<Record> records) => [
        for (final i in items)
          if (!skipped.contains(i.id) && !isDone(i, records)) i,
      ];

  /// (done, total) — skipped items don't count.
  (int, int) progress(List<Record> records) {
    final relevant = [for (final i in items) if (!skipped.contains(i.id)) i];
    return (
      relevant.where((i) => isDone(i, records)).length,
      relevant.length,
    );
  }
}

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
