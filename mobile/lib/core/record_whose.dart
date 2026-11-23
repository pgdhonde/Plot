import '../models/contact_models.dart';

/// A person records can belong to, as the "Whose" filter lists them.
class WhosePerson {
  const WhosePerson(this.key, this.label, {this.isMe = false});

  /// Stable within a session: 'me', or a lower-case name or label.
  final String key;

  /// "Me (Pournima)", "Asha (Spouse)", "Parents".
  final String label;
  final bool isMe;

  @override
  bool operator ==(Object other) => other is WhosePerson && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Relationship choices the classic form saved before records named people.
const whoseRelationshipLabels = [
  'Spouse',
  'Child',
  'Parents',
  'In-laws',
  'Grandparents',
];

/// Works out whose a record is from its "Belongs to" value, on this device.
///
/// - Empty or "Me": the person who added the record. A record a family
///   member saved as "Me" is theirs, not the viewer's.
/// - A family member's name: that member.
/// - An old relationship label ("Spouse"): the one family member with that
///   relationship, if there is exactly one; otherwise the label itself.
/// - Anything else: the name as written.
class WhoseResolver {
  WhoseResolver({
    required String myUserId,
    required String myName,
    required List<ContactItem> contacts,
  })  : _myUserId = myUserId,
        _myName = myName.trim(),
        _family = [
          for (final c in contacts)
            if (c.isFamily && c.userId != myUserId && c.displayName.trim().isNotEmpty)
              c,
        ];

  final String _myUserId;
  final String _myName;
  final List<ContactItem> _family;

  static String _norm(String s) => s.trim().toLowerCase();

  WhosePerson get me {
    final first = _myName.split(RegExp(r'\s+')).first;
    return WhosePerson('me', first.isEmpty ? 'Me' : 'Me ($first)', isMe: true);
  }

  WhosePerson _contact(ContactItem c) {
    final name = c.displayName.trim();
    return WhosePerson(
      'p:${_norm(name)}',
      c.relationship.trim().isEmpty ? name : '$name (${c.relationship.trim()})',
    );
  }

  WhosePerson _named(String name) {
    if (_myName.isNotEmpty && _norm(name) == _norm(_myName)) return me;
    for (final c in _family) {
      if (_norm(c.displayName) == _norm(name)) return _contact(c);
    }
    return WhosePerson('p:${_norm(name)}', name.trim());
  }

  /// The family members on this family's people list, for the dropdown.
  List<WhosePerson> get familyPeople => [for (final c in _family) _contact(c)];

  WhosePerson resolve({
    required String ownerUserId,
    required String ownerName,
    required String belongsTo,
  }) {
    final b = belongsTo.trim();
    if (b.isEmpty || _norm(b) == 'me') {
      if (ownerUserId == _myUserId) return me;
      for (final c in _family) {
        if (c.userId.isNotEmpty && c.userId == ownerUserId) return _contact(c);
      }
      return ownerName.trim().isEmpty
          ? const WhosePerson('p:?', 'Someone in the family')
          : _named(ownerName);
    }
    final label = whoseRelationshipLabels
        .where((l) => _norm(l) == _norm(b))
        .firstOrNull;
    if (label != null) {
      final matches = [
        for (final c in _family)
          if (_norm(c.relationship) == _norm(label)) c,
      ];
      if (matches.length == 1) return _contact(matches.single);
      return WhosePerson('r:${_norm(label)}', label);
    }
    return _named(b);
  }
}

/// Family members for the "Whose is it?" choices: name → relationship.
Map<String, String> familyWhoseChoices(
        List<ContactItem> contacts, String myUserId) =>
    {
      for (final c in contacts)
        if (c.isFamily &&
            c.userId != myUserId &&
            c.displayName.trim().isNotEmpty)
          c.displayName.trim(): c.relationship.trim(),
    };

/// The people to offer in the filter: me first, then family members, then
/// anyone else records name, alphabetically.
List<WhosePerson> whoseChoices(
    WhoseResolver resolver, Iterable<WhosePerson> found) {
  final me = resolver.me;
  final family = resolver.familyPeople;
  final seen = {me.key, for (final p in family) p.key};
  final others = {
    for (final p in found)
      if (!seen.contains(p.key)) p.key: p,
  }.values.toList()
    ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  return [me, ...family, ...others];
}
