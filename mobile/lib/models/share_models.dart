import 'models.dart';

/// Someone a record is shared with.
class ShareGrantItem {
  const ShareGrantItem({
    required this.id,
    required this.recordId,
    required this.email,
    required this.fields,
    required this.expiresAt,
  });

  final String id;
  final String recordId;
  final String email;
  final List<String> fields;
  final DateTime? expiresAt;

  String get initials => emailInitials(email);

  factory ShareGrantItem.fromJson(Map<String, dynamic> j) => ShareGrantItem(
        id: j['id'] as String,
        recordId: j['record_id'] as String,
        email: (j['recipient_email'] ?? '') as String,
        fields: List<String>.from(j['field_scope'] as List),
        expiresAt: j['expires_at'] == null
            ? null
            : DateTime.tryParse(j['expires_at'] as String),
      );
}

/// A record someone else shared with me.
class SharedWithMeItem {
  const SharedWithMeItem({
    required this.recordId,
    required this.category,
    required this.subtype,
    required this.title,
    required this.sharedBy,
    required this.fields,
    required this.expiresAt,
    this.familyId = '',
    this.familyName = '',
  });

  /// A record a family member shared with me, opened from the family space.
  factory SharedWithMeItem.fromRecord(Record r, {String familyName = ''}) =>
      SharedWithMeItem(
        recordId: r.id,
        category: r.category,
        subtype: r.subtype,
        title: r.title,
        sharedBy: r.ownerName,
        fields: [for (final f in r.fields) f.fieldKey],
        expiresAt: null,
        familyId: r.familyId,
        familyName: familyName,
      );

  final String recordId;
  final String category;
  final String subtype;
  final String title;
  final String sharedBy;
  final List<String> fields;
  final DateTime? expiresAt;

  /// The family the record belongs to.
  final String familyId;
  final String familyName;

  factory SharedWithMeItem.fromJson(Map<String, dynamic> j) => SharedWithMeItem(
        recordId: j['record_id'] as String,
        familyId: (j['family_id'] ?? '') as String,
        familyName: (j['family_name'] ?? '') as String,
        category: j['category'] as String,
        subtype: (j['subtype_meta'] ?? '') as String,
        title: (j['title_meta'] ?? '') as String,
        sharedBy: (j['shared_by'] ?? '') as String,
        fields: List<String>.from(j['field_scope'] as List),
        expiresAt: j['expires_at'] == null
            ? null
            : DateTime.tryParse(j['expires_at'] as String),
      );
}

/// Two-letter initials from an email: "asha.kulkarni@x.com" → "AK",
/// "pournimagr02@x.com" → "PO".
String emailInitials(String email) {
  final local = email.split('@').first;
  final parts =
      local.split(RegExp(r'[._\-+0-9]+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return local.isEmpty ? '?' : local[0].toUpperCase();
  if (parts.length >= 2) {
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }
  final p = parts.first;
  return (p.length >= 2 ? p.substring(0, 2) : p).toUpperCase();
}
