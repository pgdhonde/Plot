import 'package:flutter/material.dart';

/// A category as it appears inside a world (with the world's own wording).
class WorldCategory {
  const WorldCategory(this.label, this.categoryId);

  final String label;
  final String categoryId;
}

/// One of the six "worlds" orbiting the family.
class FamilyWorld {
  const FamilyWorld({
    required this.id,
    required this.name,
    required this.tagline,
    required this.icon,
    required this.color,
    required this.categories,
    this.alsoIncludes = const [],
  });

  final String id;
  final String name;
  final String tagline;
  final IconData icon;
  final Color color;
  final List<WorldCategory> categories;

  /// Other categories that belong here; shown only when they hold records,
  /// so nothing the family saved is left outside the universe.
  final List<String> alsoIncludes;

  Iterable<String> get categoryIds sync* {
    for (final c in categories) {
      yield c.categoryId;
    }
    yield* alsoIncludes;
  }
}

const familyWorlds = [
  FamilyWorld(
    id: 'build',
    name: 'What you build',
    tagline: 'Assets, ownership and obligations',
    icon: Icons.foundation_outlined,
    color: Color(0xFFF2B33D),
    categories: [
      WorldCategory('Property', 'property'),
      WorldCategory('Bank accounts', 'bank'),
      WorldCategory('Investments', 'investments'),
      WorldCategory('Loans & liabilities', 'loans'),
      WorldCategory('Jewellery', 'jewellery'),
      WorldCategory('Business', 'companies'),
    ],
    alsoIncludes: ['savings', 'crypto', 'collectibles'],
  ),
  FamilyWorld(
    id: 'protect',
    name: 'What protects you',
    tagline: 'Care, protection and continuity',
    icon: Icons.shield_outlined,
    color: Color(0xFF4CC9A6),
    categories: [
      WorldCategory('Insurance', 'insurance'),
      WorldCategory('Medical', 'health'),
      WorldCategory('Will & succession', 'wills'),
    ],
    alsoIncludes: ['history', 'emergency'],
  ),
  FamilyWorld(
    id: 'people',
    name: 'Who shows up',
    tagline: 'The people around your family',
    icon: Icons.diversity_3_outlined,
    color: Color(0xFFFF8A7A),
    categories: [
      WorldCategory('Friends', 'friends'),
      WorldCategory('Relatives', 'relatives'),
      WorldCategory('Emergency contacts', 'contacts'),
      WorldCategory('Service providers', 'providers'),
    ],
    alsoIncludes: ['caution'],
  ),
  FamilyWorld(
    id: 'proof',
    name: 'What proves it',
    tagline: 'Documents, identity and access',
    icon: Icons.verified_outlined,
    color: Color(0xFF7FA8FF),
    categories: [
      WorldCategory('Legal', 'legal'),
      WorldCategory('Digital assets', 'digital'),
      WorldCategory('Income tax', 'tax'),
      WorldCategory('IDs & certificates', 'ids'),
      WorldCategory('Documents vault', 'vault'),
    ],
    alsoIncludes: ['evidence', 'secrets'],
  ),
  FamilyWorld(
    id: 'life',
    name: 'How life works',
    tagline: 'The details that keep life moving',
    icon: Icons.sync_alt,
    color: Color(0xFFB18CFF),
    categories: [
      WorldCategory('Vehicles', 'vehicles'),
      WorldCategory('Education', 'education'),
      WorldCategory('Employment & career', 'career'),
      WorldCategory('Pets', 'pets'),
      WorldCategory('Utilities & bills', 'utilities'),
    ],
  ),
  FamilyWorld(
    id: 'legacy',
    name: 'What lives on',
    tagline: 'Memories, traditions and wisdom',
    icon: Icons.auto_awesome_outlined,
    color: Color(0xFFFFD27A),
    categories: [
      WorldCategory('Traditions & rituals', 'traditions'),
      WorldCategory('Photos & memories', 'memories'),
      WorldCategory('Recipes', 'recipes'),
    ],
  ),
];

/// The world a category belongs to, if any.
FamilyWorld? worldOf(String categoryId) {
  for (final w in familyWorlds) {
    if (w.categoryIds.contains(categoryId)) return w;
  }
  return null;
}
