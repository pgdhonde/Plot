import 'share_models.dart';

/// A family member or trusted contact the family can share records with.
class ContactItem {
  const ContactItem({
    required this.id,
    required this.email,
    required this.name,
    required this.relation,
    required this.relationship,
    required this.status,
  });

  final String id;
  final String email;
  final String name;
  final String relation; // family | trusted
  final String relationship; // Spouse, Lawyer…
  final String status; // active | pending

  bool get isFamily => relation == 'family';

  /// Has a Tijori account with keys, so records can be shared with them.
  bool get canShare => status == 'active';

  String get displayName => name.isEmpty ? email : name;
  String get initials => emailInitials(email);

  factory ContactItem.fromJson(Map<String, dynamic> j) => ContactItem(
        id: j['id'] as String,
        email: j['email'] as String,
        name: (j['name'] ?? '') as String,
        relation: j['relation'] as String,
        relationship: (j['relationship'] ?? '') as String,
        status: j['status'] as String,
      );
}

const familyRelationships = [
  'Spouse',
  'Parent',
  'Child',
  'Sibling',
  'Grandparent',
  'Other relative',
];

const trustedRelationships = [
  'Lawyer',
  'CA',
  'Financial adviser',
  'Doctor',
  'Friend',
  'Other',
];
