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
    this.appleAccountToken,
    this.appleProductId,
    this.appleFamilyShared,
    this.autoRenewing,
    this.graceEndsAt,
    this.graceFromPlan,
    this.atRisk,
  });

  factory PlanStatus.fromJson(Map<String, dynamic> j) => PlanStatus(
        graceEndsAt: j['grace_ends_at'] == null
            ? null
            : DateTime.tryParse(j['grace_ends_at'] as String)?.toLocal(),
        graceFromPlan: j['grace_from_plan'] as String?,
        atRisk: j['at_risk'] == null
            ? null
            : AtRisk.fromJson(j['at_risk'] as Map<String, dynamic>),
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
        appleAccountToken: j['apple_account_token'] as String?,
        appleProductId: j['apple_product_id'] as String?,
        appleFamilyShared: j['apple_family_shared'] as bool?,
        autoRenewing: j['auto_renewing'] as bool?,
      );

  /// false: no limits apply (pricing isn't switched on on the server).
  final bool enforced;
  final String? planId;

  /// trial | active | grace | ended
  final String? state;

  /// While set (ADR-018 phase 3): what's outside the plan is view-only and
  /// is deleted on this date unless the plan grows back.
  final DateTime? graceEndsAt;

  /// The plan before it shrank ("trial" for the trial).
  final String? graceFromPlan;

  /// What will be deleted, counts only; set during the grace period.
  final AtRisk? atRisk;

  bool get inGrace => enforced && graceEndsAt != null;

  /// trial | play | apple | granted
  final String? source;
  final DateTime? endsAt;
  final int storageUsedBytes;

  /// Sent to Google with a purchase, so it counts only for this account.
  final String? playAccountId;

  /// The Play subscription behind the plan, when bought in the app.
  final String? playProductId;
  /// Given to Apple with a purchase on iPhone (a UUID made by the server),
  /// so it counts only for this account (ADR-018 phase 5).
  final String? appleAccountToken;

  /// The App Store subscription behind the plan, when bought on iPhone.
  final String? appleProductId;

  /// The Apple plan is shared with them through Apple Family Sharing.
  final bool? appleFamilyShared;
  final bool? autoRenewing;

  bool get isPlay => source == 'play';
  bool get isApple => source == 'apple';
  bool get isAppleShare => isApple && appleFamilyShared == true;

  /// Bought in a store (not the trial, a grant or Free).
  bool get isStorePlan => (isPlay || isApple) && !isTrial && !spec.isFree;

  bool get isTrial => state == 'trial';
  PlanSpec get spec => planById(planId);

  /// "Premium (free trial)", "Super Premium", "Free".
  String get label => isTrial ? '${spec.name} (free trial)' : spec.name;
}

/// What a plan doesn't keep: counts and sizes only (ADR-018 phase 3).
class AtRisk {
  const AtRisk({
    this.records = 0,
    this.categories = 0,
    this.files = 0,
    this.storageMb = 0,
    this.categoryIds = const [],
  });

  factory AtRisk.fromJson(Map<String, dynamic> j) {
    final cats = j['categories'];
    return AtRisk(
      records: (j['records'] as num?)?.toInt() ?? 0,
      // A count in /plan; the category ids in /plan/preview.
      categories: cats is List ? cats.length : (cats as num?)?.toInt() ?? 0,
      categoryIds: cats is List ? [for (final c in cats) c as String] : const [],
      files: (j['files'] as num?)?.toInt() ?? 0,
      storageMb: (j['storage_mb'] as num?)?.toInt() ?? 0,
    );
  }

  final int records;
  final int categories;
  final int files;
  final int storageMb;
  final List<String> categoryIds;

  bool get isEmpty => records == 0 && files == 0;

  /// "37 records in 9 categories and 12 documents (180 MB)".
  String get summary {
    final parts = <String>[];
    if (records > 0) {
      parts.add('$records record${records == 1 ? '' : 's'} in $categories '
          '${categories == 1 ? 'category' : 'categories'}');
    }
    if (files > 0) {
      final size = storageMb > 0 ? ' ($storageMb MB)' : '';
      parts.add('$files document${files == 1 ? '' : 's'}$size');
    }
    return parts.join(' and ');
  }
}

/// One record or file in "Choose what to keep" (GET /plan/grace).
class GraceItem {
  const GraceItem({
    required this.id,
    required this.familyId,
    this.category = '',
    this.recordId = '',
    this.sizeBytes = 0,
    this.keepable = true,
    this.kept = false,
    this.chosen = false,
  });

  final String id;
  final String familyId;
  final String category;

  /// For a file: the record it's on.
  final String recordId;
  final int sizeBytes;

  /// A record whose category the plan includes.
  final bool keepable;

  /// Kept by the plan as things stand (chosen, or among the oldest).
  final bool kept;
  final bool chosen;
}

/// GET /plan/grace: the owner's records and files, by id.
class GraceView {
  const GraceView({
    required this.endsAt,
    required this.fromPlan,
    required this.planId,
    required this.recordsPerCategory,
    required this.storageBytes,
    required this.atRisk,
    required this.records,
    required this.files,
  });

  factory GraceView.fromJson(Map<String, dynamic> j) {
    final limits = j['limits'] as Map<String, dynamic>;
    final records = <GraceItem>[];
    final files = <GraceItem>[];
    for (final f in j['families'] as List) {
      final family = f as Map<String, dynamic>;
      final familyId = family['family_id'] as String;
      for (final r in family['records'] as List) {
        final m = r as Map<String, dynamic>;
        records.add(GraceItem(
          id: m['id'] as String,
          familyId: familyId,
          category: m['category'] as String,
          keepable: m['keepable'] as bool? ?? false,
          kept: m['kept'] as bool? ?? false,
          chosen: m['chosen'] as bool? ?? false,
        ));
      }
      for (final x in family['files'] as List) {
        final m = x as Map<String, dynamic>;
        files.add(GraceItem(
          id: m['id'] as String,
          familyId: familyId,
          recordId: m['record_id'] as String,
          sizeBytes: (m['size_bytes'] as num?)?.toInt() ?? 0,
          kept: m['kept'] as bool? ?? false,
          chosen: m['chosen'] as bool? ?? false,
        ));
      }
    }
    return GraceView(
      endsAt: DateTime.parse(j['grace_ends_at'] as String).toLocal(),
      fromPlan: j['grace_from_plan'] as String?,
      planId: limits['id'] as String,
      recordsPerCategory: (limits['records_per_category'] as num?)?.toInt(),
      storageBytes: (limits['storage_bytes'] as num?)?.toInt() ?? 0,
      atRisk: AtRisk.fromJson(j['at_risk'] as Map<String, dynamic>),
      records: records,
      files: files,
    );
  }

  final DateTime endsAt;
  final String? fromPlan;
  final String planId;
  final int? recordsPerCategory;
  final int storageBytes;
  final AtRisk atRisk;
  final List<GraceItem> records;
  final List<GraceItem> files;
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
