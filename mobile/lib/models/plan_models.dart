import 'package:flutter/material.dart';

import 'consent_models.dart';

/// Plans (ADR-018). The numbers must match backend/app/services/plans.py,
/// which is what actually enforces them; these are for display.
class PlanSpec {
  const PlanSpec({
    required this.id,
    required this.name,
    required this.priceInr,
    required this.icon,
    required this.tagline,
    required this.categoriesLabel,
    required this.recordsPerCategory,
    required this.familyMembers,
    required this.families,
    required this.trustedContacts,
    required this.storageMb,
    required this.remindersPerCategory,
    required this.tagsPerCategory,
    required this.voice,
    required this.search,
    required this.linkCategories,
    required this.printPdf,
    required this.highlights,
  });

  final String id;
  final String name;

  /// Per year. 0 for Free.
  final int priceInr;
  final IconData icon;
  final String tagline;
  final String categoriesLabel;

  /// null: no limit.
  final int? recordsPerCategory;
  final int familyMembers;
  final int families;
  final int trustedContacts;
  final int storageMb;
  final int remindersPerCategory;
  final int tagsPerCategory;
  final bool voice;
  final bool search;

  /// Categories a record may link into. 0: no linking; null: no limit.
  final int? linkCategories;
  final bool printPdf;

  /// The short list on the plan's card.
  final List<String> highlights;

  bool get isFree => priceInr == 0;
  String get priceLabel => isFree ? 'Free' : '₹${_inr(priceInr)}';

  /// "₹999 – Premium", or "Free" for Free.
  String get title => isFree ? 'Free' : '$priceLabel – $name';

  String get storageLabel => storageMb == 0
      ? 'None'
      : storageMb >= 1024
          ? '${storageMb ~/ 1024} GB'
          : '$storageMb MB';

  String get linkLabel => linkCategories == null
      ? 'Unlimited'
      : linkCategories == 0
          ? 'No'
          : 'Up to $linkCategories categories';
}

String _inr(int n) {
  final s = '$n';
  return s.length <= 3
      ? s
      : '${s.substring(0, s.length - 3)},${s.substring(s.length - 3)}';
}

const trialMonths = 2;
const trialStorageMb = 300;
const recommendedPlanId = 'premium';

const plans = <PlanSpec>[
  PlanSpec(
    id: 'free',
    name: 'Free',
    priceInr: 0,
    icon: Icons.card_giftcard_outlined,
    tagline: 'Try everything in Premium for 2 months, then keep your '
        'essential records.',
    categoriesLabel: 'Bank accounts, Insurance and Properties',
    recordsPerCategory: 3,
    familyMembers: 2,
    families: 1,
    trustedContacts: 3,
    storageMb: 0,
    remindersPerCategory: 0,
    tagsPerCategory: 0,
    voice: false,
    search: false,
    linkCategories: 0,
    printPdf: false,
    highlights: [
      'Full Premium for 2 months',
      'After the trial: Bank accounts, Insurance and Properties '
          '(3 records each)',
      '2 family members',
      '300 MB during the trial',
      '3 trusted contacts',
    ],
  ),
  PlanSpec(
    id: 'base',
    name: 'Base',
    priceInr: 99,
    icon: Icons.layers_outlined,
    tagline: 'Core records for day-to-day family needs.',
    categoriesLabel: 'Bank, Insurance, Property, Friends, Relatives, '
        'Investments, Utilities & bills, Documents vault',
    recordsPerCategory: null,
    familyMembers: 4,
    families: 1,
    trustedContacts: 3,
    storageMb: 100,
    remindersPerCategory: 3,
    tagsPerCategory: 0,
    voice: false,
    search: false,
    linkCategories: 0,
    printPdf: true,
    highlights: [
      'Key categories (Bank, Insurance, Property, Friends, Relatives, '
          'Investments, Utilities & bills, Documents vault)',
      '4 family members',
      'Document upload, 100 MB storage',
      '3 reminders per category',
      '3 trusted contacts',
      'Print PDF',
    ],
  ),
  PlanSpec(
    id: 'premium',
    name: 'Premium',
    priceInr: 999,
    icon: Icons.groups_outlined,
    tagline: 'A complete family organiser for health, finance, legal and '
        'more.',
    categoriesLabel: 'Everything in Base, plus Pets, Health, Loans, Wills, '
        'Jewellery, Income tax, Legal documents and more',
    recordsPerCategory: null,
    familyMembers: 6,
    families: 2,
    trustedContacts: 10,
    storageMb: 1024,
    remindersPerCategory: 10,
    tagsPerCategory: 5,
    voice: true,
    search: true,
    linkCategories: 5,
    printPdf: true,
    highlights: [
      'More categories (e.g. Pets, Health, Loans, Wills, Jewellery, Legal)',
      '6 family members, 2 families',
      '1 GB storage',
      '5 tags per category',
      'Voice entries and search',
      '10 reminders per category',
      '10 trusted contacts',
      'Link records across 5 categories',
    ],
  ),
  PlanSpec(
    id: 'super_premium',
    name: 'Super Premium',
    priceInr: 4999,
    icon: Icons.workspace_premium_outlined,
    tagline: 'The complete family-legacy plan for everything that matters.',
    categoriesLabel: 'Everything in Premium, plus Collectibles, Business, '
        'Digital assets, Crypto, Legal evidence, Service providers and more',
    recordsPerCategory: null,
    familyMembers: 8,
    families: 4,
    trustedContacts: 20,
    storageMb: 2048,
    remindersPerCategory: 20,
    tagsPerCategory: 10,
    voice: true,
    search: true,
    linkCategories: null,
    printPdf: true,
    highlights: [
      'Every category (e.g. Collectibles, Business, Digital assets, '
          'Crypto, Legal evidence, Service providers)',
      '8 family members, 4 families',
      '2 GB storage',
      '10 tags per category',
      '20 reminders per category',
      '20 trusted contacts',
      'Unlimited linking',
    ],
  ),
];

PlanSpec planById(String? id) =>
    plans.firstWhere((p) => p.id == id, orElse: () => plans.first);

/// The account's plan as the server reports it (GET /plan).
class PlanStatus {
  const PlanStatus({
    required this.enforced,
    this.planId,
    this.state,
    this.source,
    this.endsAt,
    this.storageUsedBytes = 0,
    this.playAccountId,
    this.playProductId,
    this.autoRenewing,
  });

  factory PlanStatus.fromJson(Map<String, dynamic> j) => PlanStatus(
        enforced: j['enforced'] as bool? ?? false,
        planId: j['plan'] as String?,
        state: j['state'] as String?,
        source: j['source'] as String?,
        endsAt: j['ends_at'] == null
            ? null
            : DateTime.tryParse(j['ends_at'] as String)?.toLocal(),
        storageUsedBytes:
            ((j['usage'] as Map?)?['storage_bytes'] as num?)?.toInt() ?? 0,
        playAccountId: j['play_account_id'] as String?,
        playProductId: j['play_product_id'] as String?,
        autoRenewing: j['auto_renewing'] as bool?,
      );

  /// false: no limits apply (pricing isn't switched on on the server).
  final bool enforced;
  final String? planId;

  /// trial | active | ended
  final String? state;

  /// trial | play | granted
  final String? source;
  final DateTime? endsAt;
  final int storageUsedBytes;

  /// Sent to Google with a purchase, so it counts only for this account.
  final String? playAccountId;

  /// The Play subscription behind the plan, when bought in the app.
  final String? playProductId;
  final bool? autoRenewing;

  bool get isPlay => source == 'play';

  bool get isTrial => state == 'trial';
  PlanSpec get spec => planById(planId);

  /// "Premium (free trial)", "Super Premium", "Free".
  String get label => isTrial ? '${spec.name} (free trial)' : spec.name;
}

// ---------------------------------------------------------------------------
// The trial notice at signup (ADR-018 decision 9; consent ledger
// `trial_notice`). The server knows the fingerprint of this exact text,
// with "[date]" where the trial's end date is shown.
// ---------------------------------------------------------------------------

const trialNoticeVersion = 'trial-notice-1.0';
const trialNoticeTitle = 'Your free trial: 2 months of Premium';
const trialNoticeBodyBeforeDate = 'You can use every Premium feature until ';
const trialNoticeBodyAfterDate =
    '. After that, your account moves to the Free plan: Bank accounts, '
    'Insurance and Properties, up to 3 records each.';
const trialNoticeWarning =
    'Anything beyond the Free plan becomes view-only for 30 days, then it is '
    "permanently deleted unless you upgrade. We'll remind you before your "
    'trial ends, and you can download your data at any time.';
const trialNoticeCheckbox = 'I understand';

/// The notice in the fixed form its fingerprint is taken of.
String trialNoticeCanonical() => [
      trialNoticeTitle,
      '$trialNoticeBodyBeforeDate[date]$trialNoticeBodyAfterDate',
      trialNoticeWarning,
      trialNoticeCheckbox,
    ].join('\n');

Future<String> trialNoticeHash() => noticeHash(trialNoticeCanonical());

/// When a trial starting now ends.
DateTime trialEndFrom(DateTime start) =>
    DateTime(start.year, start.month, start.day).add(const Duration(days: 60));
