import '../core/crypto_service.dart';

/// The user's Tijori ID (ADR-022): permanent once created, can be paused.
/// [id] is null only before encryption is set up.
class TijoriIdInfo {
  const TijoriIdInfo({this.id, this.paused = false});

  final String? id;
  final bool paused;

  factory TijoriIdInfo.fromJson(Map<String, dynamic> j) => TijoriIdInfo(
        id: j['tijori_id'] as String?,
        paused: (j['paused'] ?? false) as bool,
      );
}

/// A vendor delivery waiting in the user's inbox. Fields and files are
/// sealed to the user's account key; only metadata (sender, category, title,
/// file sizes) is readable before decryption on this device.
class InboxItem {
  const InboxItem({
    required this.id,
    required this.partnerName,
    required this.partnerKind,
    required this.category,
    required this.subtype,
    required this.title,
    required this.createdAt,
    required this.expiresAt,
    required this.fields,
    this.partnerId = '',
    this.partnerCategories = const [],
    this.connected = false,
    this.files = const [],
    this.sentBy = '',
    this.forPerson,
  });

  /// The field key [forPerson] is sealed under (envelope v2 context
  /// `dlv:<id>|fld:__for_person`), so it opens like any delivered field.
  static const forPersonKey = '__for_person';

  final String id;
  final String partnerName;
  final String partnerKind;
  final String category;
  final String subtype;
  final String title;
  final DateTime createdAt;
  final DateTime expiresAt;
  final List<EncryptedField> fields;

  // ADR-017
  final String partnerId;

  /// Where the customer may file it: the categories this partner may send
  /// to. Falls back to the delivery's own category.
  final List<String> partnerCategories;

  /// The customer accepted this partner's connection request.
  final bool connected;
  final List<DeliveryFile> files;

  // ADR-017 slice 2
  /// The staff member who sent it, as the firm names them (not verified).
  final String sentBy;

  /// Who it is for, sealed to this account; opened on the device.
  final EncryptedField? forPerson;

  List<String> get allowedCategories =>
      partnerCategories.isEmpty ? [category] : partnerCategories;

  /// Whole days until it is erased (0 on the last day).
  int daysLeft(DateTime now) {
    final left = expiresAt.difference(now);
    return left.isNegative ? 0 : left.inDays;
  }

  factory InboxItem.fromJson(Map<String, dynamic> json) => InboxItem(
        id: json['id'] as String,
        partnerName: json['partner_name'] as String,
        partnerKind: (json['partner_kind'] ?? '') as String,
        category: json['category'] as String,
        subtype: (json['subtype_meta'] ?? '') as String,
        title: (json['title_meta'] ?? '') as String,
        createdAt: DateTime.parse(json['created_at'] as String),
        expiresAt: DateTime.parse(json['expires_at'] as String),
        fields: (json['fields'] as List)
            .map((f) => EncryptedField.fromJson(f as Map<String, dynamic>))
            .toList(),
        partnerId: (json['partner_id'] ?? '') as String,
        partnerCategories: [
          for (final c in (json['partner_categories'] as List? ?? const []))
            c as String,
        ],
        connected: (json['connected'] ?? false) as bool,
        files: [
          for (final f in (json['files'] as List? ?? const []))
            DeliveryFile.fromJson(f as Map<String, dynamic>),
        ],
        sentBy: (json['sent_by'] ?? '') as String,
        forPerson: json['for_person'] == null
            ? null
            : EncryptedField.fromJson({
                ...(json['for_person'] as Map<String, dynamic>),
                'field_key': forPersonKey,
              }),
      );
}

/// A decided delivery in Received documents → History (ADR-017 slice 2).
/// Metadata only: its content was erased when it was decided.
class DeliveryHistoryItem {
  const DeliveryHistoryItem({
    required this.id,
    required this.partnerName,
    required this.category,
    required this.title,
    required this.sentBy,
    required this.files,
    required this.status,
    required this.createdAt,
    this.decidedAt,
  });

  final String id;
  final String partnerName;
  final String category;
  final String title;
  final String sentBy;
  final int files;

  /// accepted, rejected, expired or withdrawn.
  final String status;
  final DateTime createdAt;
  final DateTime? decidedAt;

  String get statusLabel => switch (status) {
        'accepted' => 'Saved',
        'rejected' => 'Rejected',
        'expired' => 'Deleted after 30 days',
        'withdrawn' => 'Deleted when you disconnected',
        _ => status,
      };

  factory DeliveryHistoryItem.fromJson(Map<String, dynamic> json) =>
      DeliveryHistoryItem(
        id: json['id'] as String,
        partnerName: json['partner_name'] as String,
        category: json['category'] as String,
        title: (json['title_meta'] ?? '') as String,
        sentBy: (json['sent_by'] ?? '') as String,
        files: (json['files'] ?? 0) as int,
        status: json['status'] as String,
        createdAt: DateTime.parse(json['created_at'] as String),
        decidedAt: json['decided_at'] == null
            ? null
            : DateTime.parse(json['decided_at'] as String),
      );
}

/// A file a partner sent with a delivery. Its name is sealed; the device
/// opens it (and the content) only when the user looks.
class DeliveryFile {
  const DeliveryFile({
    required this.id,
    required this.kind,
    required this.mimeType,
    required this.sizeBytes,
    required this.name,
    this.contentFormat = 'whole-v1',
    this.chunkCount = 0,
    this.streamHeader = '',
    this.contentWrappedDek = '',
  });

  final String id;
  final String kind;
  final String mimeType;
  final int sizeBytes;
  final SealedBytes name;

  /// ADR-023 Addendum B: "whole-v1", or "stream-v1" for a file the partner
  /// sent in 1 MiB chunks. For a chunked file [contentWrappedDek] opens the
  /// file key and [streamHeader] (base64) is the file's header; the chunks
  /// come from /inbox/{id}/files/{file id}/chunks/{n}. The server's
  /// [chunkCount] is only a hint.
  final String contentFormat;
  final int chunkCount;
  final String streamHeader;
  final String contentWrappedDek;

  bool get isStream => contentFormat == 'stream-v1';

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / 1024).ceil()} KB';
  }

  factory DeliveryFile.fromJson(Map<String, dynamic> json) => DeliveryFile(
        id: json['id'] as String,
        kind: (json['kind'] ?? 'document') as String,
        mimeType: json['mime_type'] as String,
        sizeBytes: json['size_bytes'] as int,
        name: SealedBytes.fromJson(json['name'] as Map<String, dynamic>),
        contentFormat: (json['content_format'] ?? 'whole-v1') as String,
        chunkCount: (json['chunk_count'] ?? 0) as int,
        streamHeader: (json['stream_header'] ?? '') as String,
        contentWrappedDek: (json['content_wrapped_dek'] ?? '') as String,
      );
}

/// Approving a delivery was stopped before anything was copied: its files
/// don't fit in the plan (ADR-023 Addendum B5). [message] says why.
class DeliveryNoRoom implements Exception {
  const DeliveryNoRoom(this.message);
  final String message;
  @override
  String toString() => message;
}
