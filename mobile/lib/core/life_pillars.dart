import 'package:flutter/material.dart';

/// One of the eight pillars of family life on Home. Each groups some of the
/// app's categories (by id). This grouping lives only in the app: the server
/// keeps its own grouping, which nothing here changes.
class LifePillar {
  const LifePillar({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    required this.color,
    required this.categoryIds,
  });

  final String id;
  final String name;
  final String description;
  final IconData icon;
  final Color color;
  final List<String> categoryIds;
}

const lifePillars = [
  LifePillar(
    id: 'finances',
    name: 'Finances',
    description: 'Bank accounts, savings, investments, loans and crypto',
    icon: Icons.account_balance_outlined,
    color: Color(0xFF3B5BDB),
    categoryIds: ['bank', 'savings', 'investments', 'loans', 'crypto'],
  ),
  LifePillar(
    id: 'property',
    name: 'Property & Assets',
    description: 'Homes, land, vehicles, jewellery and possessions',
    icon: Icons.home_work_outlined,
    color: Color(0xFFE8590C),
    categoryIds: ['property', 'vehicles', 'jewellery', 'collectibles'],
  ),
  LifePillar(
    id: 'insurance',
    name: 'Insurance & Bills',
    description: 'Protection, regular bills and other obligations',
    icon: Icons.shield_outlined,
    color: Color(0xFF1C7ED6),
    categoryIds: ['insurance', 'utilities'],
  ),
  LifePillar(
    id: 'people',
    name: 'Family & Contacts',
    description: 'Relatives, friends, trusted people and helpers',
    icon: Icons.diversity_3_outlined,
    color: Color(0xFFF08C00),
    categoryIds: ['relatives', 'friends', 'contacts', 'providers', 'caution'],
  ),
  LifePillar(
    id: 'records',
    name: 'Legal & Digital Records',
    description: 'Identity, documents, tax, legal matters and accounts',
    icon: Icons.folder_copy_outlined,
    color: Color(0xFFD9A400),
    categoryIds: ['legal', 'evidence', 'ids', 'tax', 'digital', 'vault'],
  ),
  LifePillar(
    id: 'legacy',
    name: 'Legacy & Memories',
    description: 'Wills, wishes, traditions and important memories',
    icon: Icons.park_outlined,
    color: Color(0xFF2B8A3E),
    categoryIds: ['wills', 'secrets', 'traditions', 'memories', 'recipes'],
  ),
  LifePillar(
    id: 'health',
    name: 'Health & Care',
    description: 'Health, emergencies, education and pets',
    icon: Icons.volunteer_activism_outlined,
    color: Color(0xFFE64980),
    categoryIds: ['health', 'history', 'emergency', 'pets', 'education'],
  ),
  LifePillar(
    id: 'work',
    name: 'Business & Work',
    description: 'Businesses you own, employment and career',
    icon: Icons.business_center_outlined,
    color: Color(0xFF5F3DC4),
    categoryIds: ['companies', 'career'],
  ),
];

/// The field that holds a record's money value in each category, best
/// first. Shown on the category inventory cards (decrypted on the device).
const valueFieldsByCategory = {
  'property': ['Estimated value'],
  'vehicles': ['Estimated value'],
  'crypto': ['Estimated value'],
  'jewellery': ['Estimated value'],
  'collectibles': ['Estimated value'],
  'investments': ['Current value', 'Invested amount'],
  'savings': ['Principal amount'],
  'loans': ['Outstanding amount', 'Loan amount'],
  'insurance': ['Sum insured'],
  'tax': ['Tax paid / refund amount'],
  'utilities': ['Amount'],
};
