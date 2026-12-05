import '../core/crypto_service.dart';
import 'type_spec_models.dart';

export 'type_spec_models.dart';

class Family {
  Family({required this.id, required this.name, required this.region, required this.role});
  final String id;
  final String name;
  final String region;
  final String role;

  /// On this family's people list but not a member: sees only the records
  /// the family shared with them, and can't add anything (ADR-003).
  bool get isGuest => role == 'guest';

  /// Manages the family's people and settings (ADR-011).
  bool get isOwner => role == 'owner';

  /// Added to someone else's family as a Family member: adds their own
  /// records (private until shared) and shares with the family (ADR-011).
  bool get isMember => role == 'member';

  factory Family.fromJson(Map<String, dynamic> j) => Family(
        id: j['id'] as String,
        name: j['name_meta'] as String,
        region: (j['region'] ?? 'IN') as String,
        role: (j['role'] ?? 'member') as String,
      );
}

class Category {
  Category({
    required this.id,
    required this.name,
    required this.icon,
    required this.pillar,
    required this.types,
    required this.fields,
    required this.actions,
    required this.related,
    this.moreFields = const [],
    this.typeSpecs = const [],
  });

  final String id;
  final String name;
  final String icon;
  final String pillar;
  final List<String> types;

  /// Core details; these decide the record's readiness score.
  final List<String> fields;

  /// Further details the form also offers; they don't count towards
  /// readiness.
  final List<String> moreFields;
  final List<String> actions;
  final List<String> related;

  /// Everything the form shows, core details first.
  List<String> get allFields => [...fields, ...moreFields];

  /// Per-type forms (ADR-014); empty from a server that doesn't serve them.
  final List<TypeSpec> typeSpecs;

  /// The types offered for new records (older-records-only types left out).
  List<TypeSpec> get pickableTypes => [
        for (final t in typeSpecs)
          if (!t.hidden) t,
      ];

  factory Category.fromJson(Map<String, dynamic> j) => Category(
        id: j['id'] as String,
        name: j['name'] as String,
        icon: (j['icon'] ?? 'doc') as String,
        pillar: j['pillar'] as String,
        types: List<String>.from(j['types'] as List),
        fields: List<String>.from(j['fields'] as List),
        moreFields: List<String>.from((j['more_fields'] ?? const []) as List),
        actions: List<String>.from(j['actions'] as List),
        related: List<String>.from(j['related'] as List),
        typeSpecs: [
          for (final t in (j['type_specs'] ?? const []) as List)
            TypeSpec.fromJson(t as Map<String, dynamic>),
        ],
      );
}

class Record {
  Record({
    required this.id,
    required this.familyId,
    required this.category,
    required this.subtype,
    required this.title,
    required this.ownerUserId,
    required this.fields,
    this.ownerName = '',
    this.ownerPublicKey = '',
    this.viewOnly = false,
  });

  /// Outside the family owner's plan (ADR-018): it can be opened, downloaded
  /// and deleted, not changed.
  final bool viewOnly;

  final String id;
  final String familyId;
  final String category;
  final String subtype;
  final String title;
  final String ownerUserId;
  final List<EncryptedField> fields;

  /// Who shared it, on records owned by someone else (empty for my own).
  final String ownerName;

  /// The owner's account key, as the server lists it (ADR-005 F2): values in
  /// a record shared with me must have been written by this key.
  final String ownerPublicKey;

  factory Record.fromJson(Map<String, dynamic> j) => Record(
        id: j['id'] as String,
        familyId: j['family_id'] as String,
        category: j['category'] as String,
        subtype: (j['subtype_meta'] ?? '') as String,
        title: (j['title_meta'] ?? '') as String,
        ownerUserId: j['owner_user_id'] as String,
        ownerName: (j['owner_name'] ?? '') as String,
        ownerPublicKey: (j['owner_public_key'] ?? '') as String,
        viewOnly: j['view_only'] as bool? ?? false,
        fields: (j['fields'] as List)
            .map((f) => EncryptedField.fromJson(f as Map<String, dynamic>))
            .toList(),
      );
}
