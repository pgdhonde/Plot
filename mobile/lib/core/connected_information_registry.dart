import 'package:flutter/material.dart';

import '../models/models.dart';

class ConnectedTopic {
  const ConnectedTopic({
    required this.id,
    required this.label,
    required this.destinationCategory,
    required this.destinationSubtype,
    required this.relationship,
    required this.fields,
    required this.icon,
    required this.helpText,
    this.subtypeOptions = const [],
  });

  final String id;
  final String label;
  final String destinationCategory;
  final String destinationSubtype;
  final String relationship;
  final List<String> fields;
  final IconData icon;
  final String helpText;

  /// Subtypes the user may pick from. Empty means [destinationSubtype] is fixed.
  final List<String> subtypeOptions;
}

class ConnectedInformationRegistry {
  static const Map<String, List<ConnectedTopic>> _topics = {
    'property': [
      ConnectedTopic(
        id: 'papers',
        label: 'Ownership & property papers',
        destinationCategory: 'legal',
        destinationSubtype: 'Property documents',
        relationship: 'papers',
        fields: [
          'Document name',
          'Registry reference',
          'Original document location',
          'Document custodian',
        ],
        icon: Icons.description_outlined,
        helpText: 'Help your family locate the papers that describe this property and its ownership.',
      ),
      ConnectedTopic(
        id: 'cover',
        label: 'Building & home insurance',
        destinationCategory: 'insurance',
        destinationSubtype: 'Home',
        relationship: 'cover',
        fields: [
          'Insurer',
          'Policy reference',
          'Sum insured',
          'Renewal date',
          'Claims contact',
        ],
        icon: Icons.shield_outlined,
        helpText: 'Keep the policy and claims contact beside the home it protects.',
      ),
      ConnectedTopic(
        id: 'mortgage',
        label: 'Home loan & repayments',
        destinationCategory: 'loans',
        destinationSubtype: 'Home loan',
        relationship: 'mortgage',
        fields: [
          'Lender',
          'Loan reference',
          'Outstanding amount',
          'Monthly instalment',
          'Next due date',
        ],
        icon: Icons.account_balance_outlined,
        helpText: 'Show the family which borrowing is linked to this property and when the next payment is due.',
      ),
      ConnectedTopic(
        id: 'bank',
        label: 'Linked bank account',
        destinationCategory: 'bank',
        destinationSubtype: 'Savings account',
        subtypeOptions: [
          'Savings account',
          'Current account',
          'Joint account',
          'NRE / NRO account',
        ],
        relationship: 'bank',
        fields: [
          'Bank name',
          'Branch',
          'Masked account number',
          'IFSC',
          'What it pays for',
        ],
        icon: Icons.account_balance_wallet_outlined,
        helpText: 'The account that pays this property’s EMI, tax, bills or '
            'receives its rent.',
      ),
      ConnectedTopic(
        id: 'lawyer',
        label: 'Property lawyer',
        destinationCategory: 'providers',
        destinationSubtype: 'Lawyer',
        relationship: 'lawyer',
        fields: [
          'Professional / firm name',
          'Email',
          'Phone',
          'Property matter handled',
          'File reference',
        ],
        icon: Icons.gavel_outlined,
        helpText: 'Record the lawyer who knows this property and what they are helping with.',
      ),
      ConnectedTopic(
        id: 'agent',
        label: 'Sale or rental agent',
        destinationCategory: 'providers',
        destinationSubtype: 'Estate agent',
        relationship: 'agent',
        fields: [
          'Professional / firm name',
          'Email',
          'Phone',
          'Sale or rental role',
          'Area covered',
          'Mandate / fee context',
        ],
        icon: Icons.apartment_outlined,
        helpText: 'Identify who can help the family sell or rent this specific property.',
      ),
      ConnectedTopic(
        id: 'maintenance',
        label: 'Society & maintenance bills',
        destinationCategory: 'legal',
        destinationSubtype: 'Maintenance bill',
        relationship: 'maintenance',
        fields: [
          'Provider / society',
          'Amount',
          'Payment frequency',
          'Next due date',
          'Receipt location',
          'Person responsible',
        ],
        icon: Icons.receipt_long_outlined,
        helpText: 'Make recurring society charges and maintenance responsibilities easy to find.',
      ),
      ConnectedTopic(
        id: 'utilities',
        label: 'Electricity, gas & water bills',
        destinationCategory: 'legal',
        destinationSubtype: 'Utility bill',
        relationship: 'utilities',
        fields: [
          'Provider',
          'Consumer name',
          'Consumer number',
          'Amount',
          'Billing period',
          'Next due date',
          'Receipt location',
        ],
        icon: Icons.bolt_outlined,
        helpText: 'Keep utility connections and their consumer numbers with the home they supply.',
      ),
      ConnectedTopic(
        id: 'tax',
        label: 'Property tax & receipts',
        destinationCategory: 'legal',
        destinationSubtype: 'Tax record',
        relationship: 'tax',
        fields: [
          'Municipal authority',
          'Assessment reference',
          'Tax year',
          'Amount',
          'Due date',
          'Receipt location',
        ],
        icon: Icons.request_quote_outlined,
        helpText: 'Keep tax references and receipts attached to the property they belong to.',
      ),
      ConnectedTopic(
        id: 'ca',
        label: 'Property tax adviser',
        destinationCategory: 'providers',
        destinationSubtype: 'CA',
        relationship: 'ca',
        fields: [
          'Professional / firm name',
          'Email',
          'Phone',
          'Property tax responsibilities',
          'Engagement reference',
        ],
        icon: Icons.calculate_outlined,
        helpText: 'Record the CA who can help review tax questions about rent, sale or ownership.',
      ),
      ConnectedTopic(
        id: 'office',
        label: 'Property family-office contact',
        destinationCategory: 'providers',
        destinationSubtype: 'Family office',
        relationship: 'office',
        fields: [
          'Office name',
          'Primary contact',
          'Email',
          'Phone',
          'Property responsibilities',
        ],
        icon: Icons.business_center_outlined,
        helpText: 'Identify the office and person coordinating this property for the family.',
      ),
      ConnectedTopic(
        id: 'emergency',
        label: 'Keys & emergency contact',
        destinationCategory: 'contacts',
        destinationSubtype: 'Emergency contact',
        relationship: 'emergency',
        fields: [
          'Contact name',
          'Phone',
          'Key / access reference location',
          'When to call',
          'Backup contact',
        ],
        icon: Icons.contact_phone_outlined,
        helpText: 'Help someone reach the right person if access or urgent repairs are needed.',
      ),
      ConnectedTopic(
        id: 'nominee',
        label: 'Nomination reference',
        destinationCategory: 'wills',
        destinationSubtype: 'Nomination',
        relationship: 'nominee',
        fields: [
          'Person name',
          'Relationship',
          'Acknowledgement reference',
          'Institution / society',
          'Review date',
        ],
        icon: Icons.person_add_alt_outlined,
        helpText: 'Record the nomination reference; its legal effect depends on the asset and applicable documents.',
      ),
      ConnectedTopic(
        id: 'heir',
        label: 'Succession & heir references',
        destinationCategory: 'wills',
        destinationSubtype: 'Legal heir',
        relationship: 'heir',
        fields: [
          'Person name',
          'Relationship',
          'Supporting document location',
          'Adviser to consult',
          'Review date',
        ],
        icon: Icons.family_restroom_outlined,
        helpText: 'Keep family and adviser references for a future succession review.',
      ),
      ConnectedTopic(
        id: 'notes',
        label: 'Family instructions',
        destinationCategory: 'secrets',
        destinationSubtype: 'Private note',
        relationship: 'notes',
        fields: [
          'Instruction summary',
          'Intended recipient',
          'When it applies',
          'Reference location',
          'Review date',
        ],
        icon: Icons.lock_outline,
        helpText: 'Keep private family context linked to this property without mixing it into the property record itself.',
      ),
    ],
  };

  /// Curated topics where they exist (e.g. property); otherwise one topic per
  /// category in the source category's `related` list, using that category's
  /// own fields and subtypes.
  static List<ConnectedTopic> topicsFor(
    String sourceCategory,
    List<Category> categories,
  ) {
    final sourceId = sourceCategory.toLowerCase();
    final curated = _topics[sourceId];
    if (curated != null) return curated;

    Category? source;
    for (final c in categories) {
      if (c.id == sourceId) {
        source = c;
        break;
      }
    }
    if (source == null) return const [];

    final result = <ConnectedTopic>[];
    for (final relatedId in source.related) {
      Category? destination;
      for (final c in categories) {
        if (c.id == relatedId) {
          destination = c;
          break;
        }
      }
      if (destination == null || destination.fields.isEmpty) continue;

      result.add(
        ConnectedTopic(
          id: destination.id,
          label: destination.name,
          destinationCategory: destination.id,
          destinationSubtype:
              destination.types.isEmpty ? '' : destination.types.first,
          subtypeOptions: destination.types,
          relationship: destination.id,
          fields: destination.fields,
          icon: iconForCategory(destination.icon),
          helpText: 'Add ${destination.name.toLowerCase()} details that '
              'belong to this ${source.name.toLowerCase()} record.',
        ),
      );
    }
    return result;
  }

  /// Maps the backend's category icon names to Material icons.
  static IconData iconForCategory(String icon) {
    switch (icon) {
      case 'home':
        return Icons.home_outlined;
      case 'shield':
        return Icons.shield_outlined;
      case 'car':
        return Icons.directions_car_outlined;
      case 'trending-up':
        return Icons.trending_up;
      case 'bank':
        return Icons.account_balance_outlined;
      case 'piggy-bank':
        return Icons.savings_outlined;
      case 'file-minus':
        return Icons.request_quote_outlined;
      case 'coins':
        return Icons.currency_bitcoin;
      case 'gem':
        return Icons.diamond_outlined;
      case 'image':
        return Icons.palette_outlined;
      case 'briefcase':
        return Icons.business_center_outlined;
      case 'scale':
        return Icons.description_outlined;
      case 'gavel':
        return Icons.gavel_outlined;
      case 'infinity':
        return Icons.all_inclusive;
      case 'phone':
        return Icons.contact_phone_outlined;
      case 'users':
        return Icons.family_restroom_outlined;
      case 'user-check':
        return Icons.how_to_reg_outlined;
      case 'alert-triangle':
        return Icons.warning_amber_outlined;
      case 'handshake':
        return Icons.handshake_outlined;
      case 'heart':
        return Icons.favorite_outline;
      case 'activity':
        return Icons.monitor_heart_outlined;
      case 'siren':
        return Icons.emergency_outlined;
      case 'paw':
        return Icons.pets_outlined;
      case 'lock':
        return Icons.lock_outline;
      case 'cloud':
        return Icons.cloud_outlined;
      case 'book':
        return Icons.menu_book_outlined;
      case 'receipt':
        return Icons.receipt_long_outlined;
      case 'id-card':
        return Icons.badge_outlined;
      case 'archive':
        return Icons.inventory_2_outlined;
      case 'school':
        return Icons.school_outlined;
      case 'badge':
        return Icons.work_outline;
      case 'bolt':
        return Icons.bolt_outlined;
      case 'flame':
        return Icons.local_fire_department_outlined;
      case 'camera':
        return Icons.photo_library_outlined;
      default:
        return Icons.link_outlined;
    }
  }
}
