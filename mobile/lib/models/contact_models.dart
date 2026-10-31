import 'dart:convert';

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
    this.userId = '',
    this.accountPublicKey = '',
    this.recordsAdded = 0,
  });

  final String id;
  final String email;
  final String name;
  final String relation; // family | trusted
  final String relationship; // Spouse, Lawyer…
  final String status; // active | pending

  /// Their Tijori account and its key, if they have one (ADR-007).
  final String userId;
  final String accountPublicKey;

  /// Shown to the family's owner: records this Family member added to the
  /// family, which removing them deletes (ADR-011).
  final int recordsAdded;

  /// Another member of the family, shown to members so they can share with
  /// them (e.g. the family's owner); not on the owner's people list.
  bool get isMemberEntry => id.startsWith('member:');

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
        userId: (j['user_id'] ?? '') as String,
        accountPublicKey: (j['account_public_key'] ?? '') as String,
        recordsAdded: (j['records_added'] ?? 0) as int,
      );
}

/// Where "Confirm it's really …" stands for a person (ADR-007 Part 4).
enum ConfirmState {
  /// Not on Tijori: nothing to confirm.
  notOnTijori,
  notConfirmed,
  confirmed,

  /// Their key changed, or a check didn't match: sharing with them pauses
  /// until they're confirmed again.
  paused,
}

/// A person this phone confirmed, and the key that was confirmed.
class PersonConfirmation {
  const PersonConfirmation(
      {required this.key, required this.at, required this.how});

  final String key;
  final DateTime at;

  /// 'in person' or 'on a call'.
  final String how;

  String encode() => jsonEncode(
      {'key': key, 'at': at.toUtc().toIso8601String(), 'how': how});

  static PersonConfirmation? decode(String? s) {
    if (s == null) return null;
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      return PersonConfirmation(
        key: j['key'] as String,
        at: DateTime.parse(j['at'] as String),
        how: (j['how'] ?? 'in person') as String,
      );
    } catch (_) {
      return null;
    }
  }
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

/// A person's private details, sealed on the device of whoever wrote them.
class ContactDetails {
  const ContactDetails({
    this.phone = '',
    this.notes = '',
    this.fee = '',
    this.days = '',
  });

  final String phone;
  final String notes;

  /// Expected fee and turnaround, as the family noted them.
  final String fee;
  final String days;

  bool get isEmpty =>
      phone.trim().isEmpty &&
      notes.trim().isEmpty &&
      fee.trim().isEmpty &&
      days.trim().isEmpty;

  factory ContactDetails.fromJson(Map<String, dynamic> j) => ContactDetails(
        phone: (j['phone'] ?? '').toString(),
        notes: (j['notes'] ?? '').toString(),
        fee: (j['fee'] ?? '').toString(),
        days: (j['days'] ?? '').toString(),
      );

  Map<String, dynamic> toJson() => {
        'phone': phone.trim(),
        'notes': notes.trim(),
        'fee': fee.trim(),
        'days': days.trim(),
      };
}
