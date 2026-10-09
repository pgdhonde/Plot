class RelationshipOption {
  const RelationshipOption({
    required this.value,
    required this.label,
  });

  final String value;
  final String label;
}


class RelationshipRules {
  static const Map<
      String,
      Map<String, List<RelationshipOption>>>
      rules = {
    'property': {
      'insurance': [
        RelationshipOption(
          value: 'insured_by',
          label: 'Insured by',
        ),
      ],
      'loan': [
        RelationshipOption(
          value: 'financed_by',
          label: 'Financed by',
        ),
      ],
      'bank_account': [
        RelationshipOption(
          value: 'emi_paid_from',
          label: 'EMI paid from',
        ),
      ],
      'person': [
        RelationshipOption(
          value: 'owned_by',
          label: 'Owned by',
        ),
        RelationshipOption(
          value: 'jointly_owned_by',
          label: 'Jointly owned by',
        ),
        RelationshipOption(
          value: 'nominee_is',
          label: 'Nominee is',
        ),
      ],
      'service_provider': [
        RelationshipOption(
          value: 'managed_by',
          label: 'Managed by',
        ),
      ],
    },

    'loan': {
      'property': [
        RelationshipOption(
          value: 'secured_by',
          label: 'Secured by',
        ),
      ],
      'bank_account': [
        RelationshipOption(
          value: 'emi_paid_from',
          label: 'EMI paid from',
        ),
      ],
      'person': [
        RelationshipOption(
          value: 'guarantor_is',
          label: 'Guarantor is',
        ),
      ],
    },

    'insurance': {
      'property': [
        RelationshipOption(
          value: 'covers',
          label: 'Covers',
        ),
      ],
      'vehicle': [
        RelationshipOption(
          value: 'covers',
          label: 'Covers',
        ),
      ],
      'person': [
        RelationshipOption(
          value: 'beneficiary_is',
          label: 'Beneficiary is',
        ),
        RelationshipOption(
          value: 'nominee_is',
          label: 'Nominee is',
        ),
      ],
    },

    'investment': {
      'bank_account': [
        RelationshipOption(
          value: 'linked_bank_account',
          label: 'Linked bank account',
        ),
      ],
      'person': [
        RelationshipOption(
          value: 'nominee_is',
          label: 'Nominee is',
        ),
      ],
      'service_provider': [
        RelationshipOption(
          value: 'advisor_is',
          label: 'Advisor is',
        ),
      ],
    },

    'vehicle': {
      'insurance': [
        RelationshipOption(
          value: 'insured_by',
          label: 'Insured by',
        ),
      ],
      'loan': [
        RelationshipOption(
          value: 'financed_by',
          label: 'Financed by',
        ),
      ],
      'service_provider': [
        RelationshipOption(
          value: 'serviced_by',
          label: 'Serviced by',
        ),
      ],
    },
  };

  static List<RelationshipOption>
      optionsFor({
    required String sourceCategory,
    required String targetCategory,
  }) {
    final source =
        sourceCategory.toLowerCase();

    final target =
        targetCategory.toLowerCase();

    final options =
        rules[source]?[target];

    if (options != null &&
        options.isNotEmpty) {
      return options;
    }

    // Generic relationships for combinations
    // not yet specifically configured.
    return const [
      RelationshipOption(
        value: 'related_to',
        label: 'Related to',
      ),
    ];
  }

  static String displayName(
    String value,
  ) {
    switch (value) {
      case 'insured_by':
        return 'Insured by';

      case 'financed_by':
        return 'Financed by';

      case 'emi_paid_from':
        return 'EMI paid from';

      case 'owned_by':
        return 'Owned by';

      case 'jointly_owned_by':
        return 'Jointly owned by';

      case 'nominee_is':
        return 'Nominee';

      case 'beneficiary_is':
        return 'Beneficiary';

      case 'managed_by':
        return 'Managed by';

      case 'serviced_by':
        return 'Serviced by';

      case 'linked_bank_account':
        return 'Linked bank account';

      case 'secured_by':
        return 'Secured by';

      case 'guarantor_is':
        return 'Guarantor';

      case 'advisor_is':
        return 'Advisor';

      case 'covers':
        return 'Covers';

      default:
        return value
            .replaceAll('_', ' ');
    }
  }

  static String inverseDisplayName(
    String value,
  ) {
    switch (value) {
      case 'financed_by':
        return 'Finances';

      case 'insured_by':
        return 'Insures';

      case 'covers':
        return 'Covered by';

      case 'owned_by':
        return 'Owns';

      case 'jointly_owned_by':
        return 'Co-owns';

      case 'managed_by':
        return 'Manages';

      case 'serviced_by':
        return 'Services';

      case 'secured_by':
        return 'Secures';

      case 'emi_paid_from':
        return 'Pays EMI for';

      default:
        return displayName(value);
    }
  }
}