import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../core/privacy_policy_text.dart';
import 'plan_models.dart';

/// Version of the Privacy Notice the consents refer to (ADR-015). Change it
/// whenever the Privacy Notice text changes: the server knows each version's
/// fingerprint and refuses a consent whose text doesn't match.
const consentNoticeVersion = 'privacy-1.3';

/// The notice shown in the share sheet before sharing (ADR-015,
/// `sharing_grant`), on the Share button and in the offer after adding a
/// record. Each share sends this version; the server records it with its
/// fingerprint. (1.0 was a longer text; older builds still show it.)
const shareReviewNoticeVersion = 'share-review-1.1';
const shareReviewNotice =
    "They'll see all its details and files. If you change a detail, they "
    "see the change. You can stop sharing at any time, but that can't "
    "undo what they've already seen.";

/// The exact Privacy Notice text, in a fixed form, for its fingerprint.
String privacyNoticeCanonical() => jsonEncode([
      for (final b in privacyPolicy) [b.kind, b.lead ?? '', b.text, b.rows],
    ]);

/// SHA-256 (hex) of [text]: the notice fingerprint sent with a consent.
Future<String> noticeHash(String text) async {
  final digest = await Sha256().hash(utf8.encode(text));
  return [
    for (final b in digest.bytes) b.toRadixString(16).padLeft(2, '0'),
  ].join();
}

Future<String> privacyNoticeHash() => noticeHash(privacyNoticeCanonical());

/// The choices made on "Your Privacy Matters" before signup.
class SignupConsent {
  const SignupConsent({
    required this.privacyNotice,
    required this.terms,
    required this.adult,
    required this.marketing,
    this.trial,
  });

  final bool privacyNotice;

  /// null when the Terms box isn't shown (no Terms document yet).
  final bool? terms;
  final bool adult;
  final bool marketing;

  /// The trial notice (ADR-018); null when it isn't shown.
  final bool? trial;

  /// purpose → ticked? (the Terms only when its box was shown)
  Map<String, bool> get ticked => {
        'privacy_notice': privacyNotice,
        if (terms != null) 'terms': terms!,
        'age_18_plus': adult,
        'marketing_email': marketing,
      };

  /// The ledger events for these choices (ADR-015): nothing is pre-ticked,
  /// so a ticked box is the person's own action.
  Future<List<Map<String, String>>> events() async {
    final hash = await privacyNoticeHash();
    return [
      for (final MapEntry(key: purpose, value: on) in ticked.entries)
        {
          'purpose': purpose,
          'action': on ? 'granted' : 'refused',
          'notice_version': consentNoticeVersion,
          'notice_hash': hash,
          'affirmative_action': on ? 'ticked_checkbox' : 'left_unticked',
        },
      if (trial != null)
        {
          'purpose': 'trial_notice',
          'action': trial! ? 'granted' : 'refused',
          'notice_version': trialNoticeVersion,
          'notice_hash': await trialNoticeHash(),
          'affirmative_action': trial! ? 'ticked_checkbox' : 'left_unticked',
        },
    ];
  }
}

/// One consent event as the server records it.
class ConsentEvent {
  const ConsentEvent({
    required this.id,
    required this.purpose,
    required this.action,
    required this.noticeVersion,
    required this.affirmativeAction,
    required this.channel,
    required this.at,
    this.recipient,
    this.categories = const [],
  });

  factory ConsentEvent.fromJson(Map<String, dynamic> j) => ConsentEvent(
        id: j['event_id'] as String,
        purpose: j['purpose_id'] as String,
        action: j['action'] as String,
        noticeVersion: (j['notice_version'] ?? '') as String,
        affirmativeAction: (j['affirmative_action'] ?? '') as String,
        channel: (j['channel'] ?? '') as String,
        at: DateTime.parse(j['event_timestamp'] as String).toLocal(),
        recipient: j['recipient'] as String?,
        categories: [
          for (final c in (j['data_categories'] as List? ?? const [])) '$c',
        ],
      );

  final String id;
  final String purpose;
  final String action;
  final String noticeVersion;
  final String affirmativeAction;
  final String channel;
  final DateTime at;

  /// Sharing: the person it was shared with (their email, if known).
  final String? recipient;
  final List<String> categories;
}

/// Where a purpose stands now.
class ConsentStatus {
  const ConsentStatus({
    required this.purpose,
    required this.title,
    required this.action,
    required this.noticeVersion,
    required this.currentVersion,
    required this.canWithdraw,
    this.at,
  });

  factory ConsentStatus.fromJson(Map<String, dynamic> j) => ConsentStatus(
        purpose: j['purpose_id'] as String,
        title: j['title'] as String,
        action: j['action'] as String?,
        noticeVersion: j['notice_version'] as String?,
        currentVersion: j['current_version'] as String?,
        canWithdraw: j['user_can_withdraw'] as bool? ?? false,
        at: j['event_timestamp'] == null
            ? null
            : DateTime.parse(j['event_timestamp'] as String).toLocal(),
      );

  final String purpose;
  final String title;

  /// null: nothing recorded yet.
  final String? action;
  final String? noticeVersion;
  final String? currentVersion;
  final bool canWithdraw;
  final DateTime? at;

  bool get granted => action == 'granted';

  /// Agreed, but to an older version of the notice.
  bool get outdated =>
      granted && currentVersion != null && noticeVersion != currentVersion;
}
