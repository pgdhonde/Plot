import '../core/crypto_service.dart';

/// A vendor delivery waiting in the user's inbox. Fields are sealed to the
/// user's account key; only metadata (sender, category, title) is readable
/// before decryption on this device.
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
  });

  final String id;
  final String partnerName;
  final String partnerKind;
  final String category;
  final String subtype;
  final String title;
  final DateTime createdAt;
  final DateTime expiresAt;
  final List<EncryptedField> fields;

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
      );
}
