/// Partners (ADR-017 slice 1): firms that ask to connect and send documents.
library;

import 'dart:typed_data';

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
    this.via = '',
    this.previousName = '',
    this.renamedAt,
  });

  /// ADR-017 slice 4: the partner portal this firm comes through; empty for
  /// a firm that works with Tijori directly. The portal, not Tijori, checks
  /// the firm's details.
  final String via;
  bool get viaPortal => via.isNotEmpty;

  /// The firm's name before its last change, and when it changed.
  final String previousName;
  final DateTime? renamedAt;

  /// The firm changed its name after this customer connected, so the
  /// customer is told once, at their next share.
  bool get renamedSinceConnected =>
      previousName.isNotEmpty &&
      renamedAt != null &&
      (decidedAt == null || renamedAt!.isAfter(decidedAt!));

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
  String get kindLabel => partnerKindLabel(partnerKind);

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
        via: (json['via'] ?? '') as String,
        previousName: (json['previous_name'] ?? '') as String,
        renamedAt: json['renamed_at'] == null
            ? null
            : DateTime.parse(json['renamed_at'] as String),
      );
}

/// "CA", "MFD" … for display.
String partnerKindLabel(String kind) => switch (kind.toLowerCase()) {
      'ca' => 'Chartered accountant',
      'mfd' => 'Mutual fund distributor',
      'insurance' || 'insurance_planner' => 'Insurance planner',
      'lawyer' => 'Lawyer',
      'builder' => 'Builder',
      // ADR-017 decision 4, firm types added 2026-12-18.
      'investment_advisor' => 'Investment adviser',
      'wealth_manager' => 'Wealth manager',
      'family_office' => 'Family office',
      'bank' => 'Bank',
      'nbfc' => 'NBFC',
      'estate_agent' => 'Estate agent',
      'property_consultant' => 'Builder / property consultant',
      'professional_services' => 'Professional service provider',
      'corporate_hr' => 'Corporate / HR',
      'residential_society' => 'Residential society',
      '' => 'Partner',
      final k => k[0].toUpperCase() + k.substring(1).replaceAll('_', ' '),
    };

/// Reasons for reporting a firm (ADR-017 slice 2).
const partnerReportReasons = {
  'spam': 'Spam or unwanted messages',
  'impersonation': 'Pretending to be someone else',
  'wrong_request': 'Asked for something it should not',
  'other': 'Something else',
};

// ---------------------------------------------------------------------------
// Sharing with a partner and partner requests (ADR-017 slice 3)
// ---------------------------------------------------------------------------

/// The review screen before sharing with a firm. Its SHA-256, with the
/// placeholders as written here, is recorded with the share (consent
/// ledger, ADR-015); the server knows the same fingerprint
/// (NOTICES["partner_share"]). Changing a single character needs a new
/// version on both sides.
const partnerShareNoticeVersion = 'partner-share-1.0';
const partnerShareNotice =
    "You're sharing these items with [firm] for [purpose] until [date]. "
    "They are encrypted on this phone so only [firm] can open them; Tijori "
    "can't read them. [Firm] can download copies. Revoking stops access in "
    "Tijori but can't delete copies already downloaded. [Firm] is "
    'responsible for how it uses what you share.';

/// The notice as shown, with the firm, purpose and end date filled in.
String partnerShareNoticeFor(String firm, String purpose, String date) =>
    partnerShareNotice
        .replaceAll('[firm]', firm)
        .replaceAll('[Firm]', firm)
        .replaceAll('[purpose]', purpose)
        .replaceAll('[date]', date);

/// Why a firm wants documents (a fixed list, same as the server).
const partnerPurposes = {
  'itr_filing': 'filing income tax',
  'investment_review': 'an investment review',
  'insurance_servicing': 'insurance servicing',
  'kyc': 'KYC',
  'loan_application': 'a loan application',
  'legal_matter': 'a legal matter',
  'other': 'another reason',
};

/// How long a firm can open what is shared: a fixed 30 days, not chosen
/// by the customer (one of ADR-017's 7/30/90 periods; the server accepts
/// only those).
const partnerShareAccessDays = 30;

/// The firm's encryption key, as the server gives it.
class FirmKey {
  const FirmKey({
    required this.partnerId,
    required this.publicKey,
    required this.version,
    required this.status,
    this.fileFormats = const ['whole-v1'],
  });

  final String partnerId;
  final String? publicKey;
  final int version;

  /// What the firm's software reads (ADR-023 Addendum A1).
  final List<String> fileFormats;

  /// The firm reads files sent in chunks, so files over 10 MB can go.
  bool get acceptsStream => fileFormats.contains('stream-v1');

  /// none, unconfirmed or confirmed. Only a confirmed key can be shared to.
  final String status;

  bool get canReceive => status == 'confirmed' && publicKey != null;

  /// What this phone remembers ("pins") for the firm.
  String get pin => 'v$version:$publicKey';

  factory FirmKey.fromJson(Map<String, dynamic> j) => FirmKey(
        partnerId: j['partner_id'] as String,
        publicKey: j['public_key'] as String?,
        version: (j['key_version'] ?? 0) as int,
        status: (j['status'] ?? 'none') as String,
        fileFormats: _formats(j['file_formats']),
      );
}

List<String> _formats(Object? raw) => raw is List
    ? [for (final f in raw) f as String]
    : const ['whole-v1'];

/// Whether the firm's key matches what this phone pinned.
enum FirmKeyCheck { ready, notReady, changed }

/// One staff member's key at a firm behind a partner portal (ADR-017
/// slice 4). Made on the staff member's own device; Tijori fetched only the
/// public half from the portal.
class StaffKey {
  const StaffKey({
    required this.keyId,
    required this.publicKey,
    required this.version,
    this.isHead = false,
  });

  final String keyId;
  final String publicKey; // base64, 32 bytes (X25519)
  final int version;

  /// The firm marked this key as its head.
  final bool isHead;

  factory StaffKey.fromJson(Map<String, dynamic> j) => StaffKey(
        keyId: j['key_id'] as String,
        publicKey: j['public_key'] as String,
        version: (j['version'] ?? 1) as int,
        isHead: j['is_head'] == true,
      );
}

/// The staff a firm behind a portal assigned to this customer, with their
/// current keys; a share to the firm is sealed to each of them and to no
/// one else at the firm. While no one is assigned, the firm head alone
/// ([toHead]).
class StaffKeys {
  const StaffKeys(
      {required this.partnerId,
      required this.keys,
      this.toHead = false,
      this.fileFormats = const ['whole-v1']});

  final String partnerId;
  final List<StaffKey> keys;

  /// What the firm's software reads (ADR-023 Addendum A1).
  final List<String> fileFormats;

  /// The firm reads files sent in chunks, so files over 10 MB can go.
  bool get acceptsStream => fileFormats.contains('stream-v1');

  /// No staff is assigned to this customer yet: [keys] is the firm head's.
  final bool toHead;

  bool get canReceive => keys.isNotEmpty;

  /// The key ids, in order, as shown to the customer.
  List<String> get keyIds => [for (final k in keys) k.keyId]..sort();

  /// key id -> key, read back from a [pin].
  static Map<String, String> keysInPin(String pin) => {
        for (final part in pin.split(';'))
          if (part.indexOf('=') case final i when i > 0)
            part.substring(0, i): part.substring(i + 1),
      };

  /// What this phone remembers ("pins") for the firm: every key id and key,
  /// in key id order, so adding, removing or changing any key shows.
  String get pin {
    final sorted = [...keys]..sort((a, b) => a.keyId.compareTo(b.keyId));
    return sorted.map((k) => '${k.keyId}=${k.publicKey}').join(';');
  }

  factory StaffKeys.fromJson(Map<String, dynamic> j) => StaffKeys(
        partnerId: j['partner_id'] as String,
        toHead: j['to_head'] == true,
        fileFormats: _formats(j['file_formats']),
        keys: [
          for (final k in (j['keys'] as List? ?? const []))
            StaffKey.fromJson(k as Map<String, dynamic>),
        ],
      );
}

/// What a share to a firm is sealed to (ADR-017): the firm's own key for a
/// firm that works with Tijori directly, or, for a firm behind a portal,
/// the staff it assigned to this customer.
class ShareKeys {
  const ShareKeys.firm(FirmKey this.firm) : staff = null;
  const ShareKeys.staff(StaffKeys this.staff) : firm = null;

  final FirmKey? firm;
  final StaffKeys? staff;

  /// Files over 10 MB can be shared (ADR-023 Addendum A2).
  bool get acceptsStream => firm?.acceptsStream ?? staff!.acceptsStream;
}

/// How the assigned staff changed since this phone last shared with the
/// firm: key ids added, removed, or kept with a new key.
class StaffChange {
  const StaffChange(
      {this.added = const [], this.removed = const [], this.newKey = const []});

  final List<String> added;
  final List<String> removed;
  final List<String> newKey;
}

/// Something shared with a firm (metadata; the items are encrypted).
class PartnerShareInfo {
  const PartnerShareInfo({
    required this.id,
    required this.partnerId,
    required this.partnerName,
    required this.category,
    required this.purpose,
    required this.accessDays,
    required this.fieldCount,
    required this.filesExpected,
    required this.filesReceived,
    required this.status,
    required this.createdAt,
    required this.expiresAt,
    this.requestId,
    this.endedAt,
    this.accessLog = const [],
  });

  final String id;
  final String partnerId;
  final String partnerName;
  final String category;
  final String purpose;
  final int accessDays;
  final int fieldCount;
  final int filesExpected;
  final int filesReceived;

  /// uploading, active, revoked, expired or abandoned.
  final String status;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String? requestId;
  final DateTime? endedAt;

  /// (action, when): "opened" or "file_downloaded", newest first.
  final List<(String, DateTime)> accessLog;

  bool get isActive => status == 'active';

  String get statusLabel => switch (status) {
        'active' => 'Shared',
        'uploading' => 'Not finished',
        'revoked' => 'Stopped',
        'expired' => 'Ended',
        'abandoned' => 'Not finished',
        _ => status,
      };

  factory PartnerShareInfo.fromJson(Map<String, dynamic> j) => PartnerShareInfo(
        id: j['id'] as String,
        partnerId: j['partner_id'] as String,
        partnerName: j['partner_name'] as String,
        category: j['category'] as String,
        purpose: j['purpose'] as String,
        accessDays: (j['access_days'] ?? 30) as int,
        fieldCount: (j['field_count'] ?? 0) as int,
        filesExpected: (j['files_expected'] ?? 0) as int,
        filesReceived: (j['files_received'] ?? 0) as int,
        status: j['status'] as String,
        createdAt: DateTime.parse(j['created_at'] as String),
        expiresAt: DateTime.parse(j['expires_at'] as String),
        requestId: j['request_id'] as String?,
        endedAt: j['ended_at'] == null
            ? null
            : DateTime.parse(j['ended_at'] as String),
        accessLog: [
          for (final e in (j['access_log'] as List? ?? const []))
            (
              (e as Map<String, dynamic>)['action'] as String,
              DateTime.parse(e['at'] as String),
            ),
        ],
      );
}

/// One thing a firm asked for, with its name opened on this phone.
class PartnerRequestItem {
  const PartnerRequestItem({
    required this.id,
    required this.category,
    required this.subtype,
    required this.name,
    required this.status,
  });

  final String id;
  final String category;
  final String subtype;

  /// What the firm called it (opened on this phone); the sub-type if it
  /// couldn't be opened.
  final String name;

  /// open, shared or declined.
  final String status;

  bool get isOpen => status == 'open';
}

/// A firm asking for documents.
class PartnerRequestInfo {
  const PartnerRequestInfo({
    required this.id,
    required this.partnerId,
    required this.partnerName,
    required this.partnerKind,
    required this.purpose,
    required this.dueDate,
    required this.status,
    required this.items,
    required this.createdAt,
    this.reason,
    this.forPerson,
    this.via = '',
  });

  final String id;
  final String partnerId;
  final String partnerName;
  final String partnerKind;

  /// The partner portal the firm comes through; empty if direct.
  final String via;
  final String purpose;
  final DateTime dueDate;

  /// open, partly_answered, answered, declined, expired or withdrawn.
  final String status;
  final List<PartnerRequestItem> items;
  final DateTime createdAt;

  /// Opened on this phone; null when the firm gave none.
  final String? reason;
  final String? forPerson;

  bool get isOpen => status == 'open' || status == 'partly_answered';

  String get statusLabel => switch (status) {
        'open' => 'Waiting for you',
        'partly_answered' => 'Partly answered',
        'answered' => 'Answered',
        'declined' => 'Declined',
        'expired' => 'Expired',
        'withdrawn' => 'Ended',
        _ => status,
      };
}

/// A ticked file is over 10 MB: firms can't receive files that large yet
/// (ADR-023). Nothing was sent.
class PartnerFileTooLarge implements Exception {
  const PartnerFileTooLarge(this.name);
  final String name;

  String get message => '"$name" is over 10 MB. Files that large can\'t be '
      'shared with a firm yet. Untick it and try again.';
}

/// A file to share with a firm: already opened on this phone, or, for a
/// file over 10 MB (ADR-023 Addendum A2), opened piece by piece while it is
/// sent, so the whole file is never in memory.
class PartnerShareFileInput {
  const PartnerShareFileInput({
    required this.name,
    required this.mimeType,
    required List<int> this.bytes,
    this.kind = 'document',
  })  : read = null,
        size = null;

  /// A file sent in chunks: [read] opens the customer's file on this phone
  /// and hands the plain pieces to its sink, in order; it must throw if any
  /// piece fails to open (and then nothing sent so far counts).
  const PartnerShareFileInput.chunked({
    required this.name,
    required this.mimeType,
    required int sizeBytes,
    required Future<void> Function(Future<void> Function(Uint8List piece) sink)
        this.read,
    this.kind = 'document',
  })  : bytes = null,
        size = sizeBytes;

  final String name;
  final String mimeType;
  final List<int>? bytes;
  final Future<void> Function(Future<void> Function(Uint8List piece) sink)?
      read;
  final int? size;
  final String kind;

  bool get isChunked => read != null;
  int get sizeBytes => size ?? bytes!.length;
}
