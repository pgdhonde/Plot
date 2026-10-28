/// Automatic nomination checks, worked out on this device from details the
/// family has already saved (decrypted locally; nothing extra is uploaded):
///
/// - does this nominee appear in the will (executor or beneficiaries)?
/// - has the record been shared with the nominee in Tijori, so they know it
///   exists?
/// - across all accounts and policies: which have no nominee, and who are
///   the nominees?
library;

/// Words in a name field that aren't part of anyone's name.
const _notNames = {
  'mr', 'mrs', 'ms', 'miss', 'shri', 'smt', 'kum', 'dr', 'late', //
  'wife', 'husband', 'spouse', 'son', 'daughter', 'mother', 'father',
  'brother', 'sister', 'child', 'children', 'grandson', 'granddaughter',
  'nominee', 'nominees', 'and', 'the', 'for', 'with', 'share', 'shares',
  'percent', 'equal', 'equally', 'my', 'our', 'gets', 'will', 'all',
};

/// Lower-case name words of [text] (Latin or Devanagari, 3+ letters).
Set<String> nameTokens(String text) => {
      for (final m
          in RegExp(r'[A-Za-zऀ-ॿ]{3,}').allMatches(text.toLowerCase()))
        if (!_notNames.contains(m[0])) m[0]!,
    };

/// The nominee's name as written, without "(wife)", "50%" and the like.
String displayName(String nominee) {
  final first = nominee.split(RegExp(r'[,(/;]|\band\b|&')).first;
  return first.replaceAll(RegExp(r'[0-9%]+'), '').trim();
}

/// True if every name word of [name] appears in [text]: "Asha Dhonde"
/// matches "my wife Asha Dhonde gets the flat"; "Asha Patil" does not.
bool nameAppearsIn(String name, String text) {
  final wanted = nameTokens(displayName(name));
  if (wanted.isEmpty) return false;
  final words = nameTokens(text);
  return wanted.every(words.contains);
}

/// The result of one automatic check. [done] is null when it can't be
/// worked out (the user may tick it by hand); [note] says why.
class AutoCheck {
  const AutoCheck(this.done, this.note);
  final bool? done;
  final String note;
}

/// Is the nominee named in the will?
AutoCheck checkAgainstWill(String? nominee, List<String> willTexts) {
  if (nominee == null || nominee.trim().isEmpty) {
    return const AutoCheck(null, 'Add a nominee first.');
  }
  if (willTexts.isEmpty) {
    return const AutoCheck(
        null, 'Add your will in Wills & succession to check this.');
  }
  final name = displayName(nominee);
  return willTexts.any((t) => nameAppearsIn(nominee, t))
      ? AutoCheck(true, '$name is named in your will.')
      : AutoCheck(false, "$name isn't named in your will.");
}

/// A person on the family's people list.
typedef Person = ({String name, String email});

/// Does the nominee know this exists — is it shared with them in Tijori?
AutoCheck checkShared(
    String? nominee, List<Person> people, Set<String> sharedWithEmails) {
  if (nominee == null || nominee.trim().isEmpty) {
    return const AutoCheck(null, 'Add a nominee first.');
  }
  final name = displayName(nominee);
  final person = people
      .where((p) => p.name.trim().isNotEmpty && nameAppearsIn(p.name, nominee))
      .firstOrNull;
  if (person == null) {
    return AutoCheck(
        null, 'Add $name to your people to share this with them.');
  }
  final shared = sharedWithEmails
      .map((e) => e.toLowerCase())
      .contains(person.email.toLowerCase());
  return shared
      ? AutoCheck(true, 'Shared with ${person.name} in Tijori.')
      : AutoCheck(false, "Not shared with ${person.name} yet.");
}

/// Nominees across the family's accounts and policies.
class NomineeOverview {
  NomineeOverview(List<({String title, String? nominee})> items)
      : total = items.length,
        missing = [
          for (final i in items)
            if (i.nominee == null || i.nominee!.trim().isEmpty) i.title,
        ],
        byNominee = _count(items);

  final int total;

  /// Titles of accounts and policies with no nominee.
  final List<String> missing;

  /// How many accounts each nominee covers, most first.
  final Map<String, int> byNominee;

  int get covered => total - missing.length;

  static Map<String, int> _count(List<({String title, String? nominee})> items) {
    final counts = <String, int>{};
    for (final i in items) {
      final n = i.nominee?.trim() ?? '';
      if (n.isEmpty) continue;
      final name = displayName(n);
      // "Asha" and "Asha Dhonde" are counted as the same person.
      final key = counts.keys.firstWhere(
          (k) => nameAppearsIn(k, name) || nameAppearsIn(name, k),
          orElse: () => name);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {for (final e in sorted) e.key: e.value};
  }
}
