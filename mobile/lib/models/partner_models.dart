/// Partners (ADR-017 slice 1): firms that ask to connect and send documents.
library;

/// The notice on the "Connect with this partner?" screen. Its SHA-256 is
/// recorded with the customer's answer (consent ledger, ADR-015); the server
/// knows the same fingerprint (NOTICES["partner_connect"]). Changing a single
/// character needs a new version on both sides.
const partnerConnectNoticeVersion = 'partner-connect-1.0';
const partnerConnectNotice =
    'Connecting lets this partner send documents to your Partners inbox, '
    'only in the categories shown. Nothing goes into your vault until you '
    "approve it, and they can't see anything in your vault. You can "
    'disconnect or block them at any time.';

/// A partner as the customer sees it.
class PartnerConnection {
  const PartnerConnection({
    required this.id,
    required this.partnerId,
    required this.partnerName,
    required this.partnerKind,
    required this.categories,
    required this.status,
    required this.requestedAt,
    this.decidedAt,
    this.contacts = const {},
  });

  /// The firm's directory entry ("Details given by the firm", ADR-017
  /// slice 2): phone, email, website, address, privacy_contact,
  /// grievance_contact. Only the ones it gave.
  final Map<String, String> contacts;

  static const contactLabels = {
    'phone': 'Phone',
    'email': 'Email',
    'website': 'Website',
    'address': 'Address',
    'privacy_contact': 'Privacy contact',
    'grievance_contact': 'Grievance contact',
  };

  final String id;
  final String partnerId;
  final String partnerName;
  final String partnerKind;

  /// Categories this partner may send to (and the customer may file its
  /// documents in).
  final List<String> categories;

  /// pending, active, declined, blocked or disconnected.
  final String status;
  final DateTime requestedAt;
  final DateTime? decidedAt;

  bool get isPending => status == 'pending';
  bool get isActive => status == 'active';

  /// "CA", "MFD" … for display.
  String get kindLabel => switch (partnerKind.toLowerCase()) {
        'ca' => 'Chartered accountant',
        'mfd' => 'Mutual fund distributor',
        'insurance' || 'insurance_planner' => 'Insurance planner',
        'lawyer' => 'Lawyer',
        'builder' => 'Builder',
        '' => 'Partner',
        final k => k[0].toUpperCase() + k.substring(1),
      };

  String get statusLabel => switch (status) {
        'pending' => 'Waiting for you',
        'active' => 'Connected',
        'declined' => 'Declined',
        'blocked' => 'Blocked',
        'disconnected' => 'Disconnected',
        _ => status,
      };

  factory PartnerConnection.fromJson(Map<String, dynamic> json) =>
      PartnerConnection(
        id: json['id'] as String,
        partnerId: json['partner_id'] as String,
        partnerName: json['partner_name'] as String,
        partnerKind: (json['partner_kind'] ?? '') as String,
        categories: [
          for (final c in (json['categories'] as List? ?? const [])) c as String,
        ],
        status: json['status'] as String,
        requestedAt: DateTime.parse(json['requested_at'] as String),
        decidedAt: json['decided_at'] == null
            ? null
            : DateTime.parse(json['decided_at'] as String),
        contacts: {
          for (final e in ((json['contacts'] as Map?) ?? const {}).entries)
            e.key as String: e.value as String,
        },
      );
}

/// Reasons for reporting a firm (ADR-017 slice 2).
const partnerReportReasons = {
  'spam': 'Spam or unwanted messages',
  'impersonation': 'Pretending to be someone else',
  'wrong_request': 'Asked for something it should not',
  'other': 'Something else',
};
