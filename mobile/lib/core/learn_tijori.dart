// "Learn about Tijori": the explainer mindmap's content, from the product
// owner's mockup (Tijori_Mindmap_Free_Move_360.html). Emoji are replaced by
// the app's icons. Left out on purpose: "Readiness score" (switched off),
// "Dream Labs & life decisions" (doesn't exist) and "Important security
// limitation" (a note to the team).
import 'package:flutter/material.dart';

/// What a topic's main button does.
enum LearnAction { none, family, asset, task }

class LearnTopic {
  const LearnTopic(this.title, this.icon, this.description,
      [this.action = LearnAction.none]);

  final String title;
  final IconData icon;
  final String description;
  final LearnAction action;
}

class LearnBranch {
  const LearnBranch({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.soft,
    required this.description,
    required this.left,
    required this.topics,
    this.countWord = 'topics',
  });

  final String id;
  final String name;
  final IconData icon;
  final Color color;
  final Color soft;
  final String description;

  /// Drawn on the left of the centre (otherwise the right).
  final bool left;
  final List<LearnTopic> topics;

  /// "12 topics", "12 uses", "10 facts".
  final String countWord;

  String get countLabel => '${topics.length} $countWord';
}

const learnTijoriTitle = 'Tijori.ai';
const learnTijoriSubtitle =
    'Your Real Tijori • Family information, decisions & support';
const learnTijoriDescription =
    'Your family information, documents, wealth records, trusted support '
    'network, responsibilities, and continuity knowledge connected in one '
    'secure family system.';

const learnBranches = <LearnBranch>[
  LearnBranch(
    id: 'concept',
    name: 'What is Tijori.ai?',
    icon: Icons.diamond_outlined,
    color: Color(0xFF3875D7),
    soft: Color(0xFFE9F1FF),
    description: 'A secure family information system',
    left: true,
    topics: [
      LearnTopic('Your Real Tijori', Icons.diamond_outlined,
          'More than money: preserve what matters'),
      LearnTopic('Family Operating System', Icons.home_outlined,
          'Information, responsibility and support'),
      LearnTopic('Multi-family, multi-generation', Icons.park_outlined,
          'Different families and generations connected'),
      LearnTopic('Information + documents + intelligence',
          Icons.extension_outlined, 'Know what exists and what needs action'),
      LearnTopic('Family continuity', Icons.autorenew,
          'Keep knowledge accessible across life events'),
      LearnTopic('Why not Excel / email / diary?', Icons.menu_book_outlined,
          'Avoid fragmented files and unclear access'),
      LearnTopic('Family readiness', Icons.explore_outlined,
          'Know what is missing before a crisis'),
    ],
  ),
  LearnBranch(
    id: 'children',
    name: 'Children & Dependents',
    icon: Icons.backpack_outlined,
    color: Color(0xFF8B60CE),
    soft: Color(0xFFF1EAFF),
    description: 'Help children thrive and stay protected',
    left: false,
    countWord: 'uses',
    topics: [
      LearnTopic('School admissions', Icons.school_outlined,
          'Records, deadlines and contacts'),
      LearnTopic('Education certificates', Icons.workspace_premium_outlined,
          'Marksheets and degrees'),
      LearnTopic('Fees and scholarships', Icons.payments_outlined,
          'Due dates and supporting documents'),
      LearnTopic('Medical and vaccination history', Icons.vaccines_outlined,
          'Records and emergency references'),
      LearnTopic(
          'Allergies and special needs',
          Icons.medical_information_outlined,
          'Critical guidance for caregivers'),
      LearnTopic('School and activity contacts', Icons.call_outlined,
          'Teachers, coaches and transport'),
      LearnTopic('Child emergency guardians', Icons.volunteer_activism_outlined,
          'Who can step in if needed'),
      LearnTopic('Education savings planning', Icons.trending_up,
          'Policies and investment references'),
      LearnTopic('Passports and identity records', Icons.badge_outlined,
          'Store essential details'),
      LearnTopic('Hobbies and achievements', Icons.emoji_events_outlined,
          'Preserve milestones and memories'),
      LearnTopic('Growing-up responsibilities', Icons.self_improvement,
          'Prepare for independence'),
      LearnTopic('Family traditions for children', Icons.auto_stories_outlined,
          'Transfer knowledge and values'),
    ],
  ),
  LearnBranch(
    id: 'wealth',
    name: 'Wealth & Assets',
    icon: Icons.account_balance_outlined,
    color: Color(0xFF0E9A81),
    soft: Color(0xFFDEF8EF),
    description: 'Keep track of financial information',
    left: true,
    topics: [
      LearnTopic('Bank accounts', Icons.account_balance_outlined,
          'Accounts and nominee references'),
      LearnTopic('Investments', Icons.trending_up,
          'Mutual funds, stocks and deposits'),
      LearnTopic('Insurance policies', Icons.shield_outlined,
          'Life, health and general coverage'),
      LearnTopic('Loans & EMIs', Icons.credit_card,
          'Outstanding dues and payment dates'),
      LearnTopic(
          'Property', Icons.house_outlined, 'Ownership and title records'),
      LearnTopic('Jewellery & valuables', Icons.diamond_outlined,
          'Asset records and locations'),
      LearnTopic(
          'Lockers', Icons.lock_outline, 'Locations and access information'),
      LearnTopic('Vehicles', Icons.directions_car_outlined,
          'Registration, insurance and service'),
      LearnTopic('Digital assets & crypto', Icons.currency_bitcoin,
          'Record existence and recovery guidance'),
      LearnTopic('Receivables and liabilities', Icons.receipt_long_outlined,
          'Amounts owed or due'),
      LearnTopic('Nominees and legal heirs', Icons.groups_outlined,
          'Link responsible people to records'),
      LearnTopic('Bills & subscriptions', Icons.event_outlined,
          'Track payments and renewals'),
    ],
  ),
  LearnBranch(
    id: 'seniors',
    name: 'Senior Citizens',
    icon: Icons.elderly,
    color: Color(0xFFD88B25),
    soft: Color(0xFFFFF2DB),
    description: 'Support aging parents with dignity',
    left: false,
    topics: [
      LearnTopic('Medicine schedules', Icons.medication_outlined,
          'Medication lists and timings'),
      LearnTopic('Doctors and hospitals', Icons.local_hospital_outlined,
          'Treatment and care contacts'),
      LearnTopic('Medical reports', Icons.monitor_heart_outlined,
          'History, prescriptions and tests'),
      LearnTopic('Emergency caregivers', Icons.handshake_outlined,
          'Local trusted contacts'),
      LearnTopic('Pension and benefits', Icons.savings_outlined,
          'Payment and scheme records'),
      LearnTopic('Policy renewals', Icons.shield_outlined,
          'Insurance dates and documents'),
      LearnTopic('Home help contacts', Icons.cleaning_services_outlined,
          'Drivers, caretakers and technicians'),
      LearnTopic('Mobility and travel support', Icons.local_taxi_outlined,
          'Arrange help when needed'),
      LearnTopic('Important passwords guidance', Icons.key_outlined,
          'Secure recovery instructions only'),
      LearnTopic('Senior property information', Icons.holiday_village_outlined,
          'Ownership and maintenance details'),
      LearnTopic('Care calendar', Icons.calendar_month_outlined,
          'Check-ins and appointments'),
      LearnTopic('Support when children live away', Icons.public,
          'Share essential records selectively'),
    ],
  ),
  LearnBranch(
    id: 'support',
    name: 'Family Support Network',
    icon: Icons.family_restroom,
    color: Color(0xFFE46C76),
    soft: Color(0xFFFFF0F1),
    description: 'Who helps whom, when and how',
    left: true,
    topics: [
      LearnTopic('Add family member', Icons.person_add_alt_1_outlined,
          'Create your trusted circle', LearnAction.family),
      LearnTopic('Multi-family membership', Icons.groups_2_outlined,
          'Organize and connect families'),
      LearnTopic('Trusted relatives & friends', Icons.favorite_border,
          'Who to contact for what'),
      LearnTopic('Emergency support network', Icons.emergency_outlined,
          'Contacts for urgent situations'),
      LearnTopic('Doctors, CAs and lawyers', Icons.medical_services_outlined,
          'External advisors and professionals'),
      LearnTopic('Family roles and responsibilities', Icons.explore_outlined,
          'Who does what'),
      LearnTopic('Selective information sharing', Icons.key_outlined,
          'Different access for different people'),
      LearnTopic('Joint asset ownership', Icons.handshake_outlined,
          'Connect multiple family members'),
      LearnTopic('Cross-family help', Icons.link, 'Support between families'),
      LearnTopic('Caregiving coordination', Icons.volunteer_activism_outlined,
          'Help children and senior members'),
    ],
  ),
  LearnBranch(
    id: 'emergency',
    name: 'Emergency Readiness',
    icon: Icons.emergency_outlined,
    color: Color(0xFFDC6262),
    soft: Color(0xFFFFEAEA),
    description: 'Act quickly when life changes suddenly',
    left: false,
    topics: [
      LearnTopic('Medical emergency', Icons.emergency_outlined,
          'Share doctors, reports and contacts'),
      LearnTopic('Hospitalization', Icons.local_hospital_outlined,
          'Critical information for caregivers'),
      LearnTopic('Accident or sudden crisis', Icons.sos_outlined,
          'Find documents and support'),
      LearnTopic('Death in the family', Icons.local_florist_outlined,
          'Continuity, duties and key records'),
      LearnTopic('Lost phone or documents', Icons.phone_android,
          'Know what to recover'),
      LearnTopic('Fire, flood or disaster', Icons.flood_outlined,
          'Access essential information'),
      LearnTopic('Unexpected travel', Icons.flight_takeoff,
          'Relevant documents and contact details'),
      LearnTopic('Dependent care during absence', Icons.child_care_outlined,
          'Who takes care of whom'),
      LearnTopic('Emergency bills and cash needs', Icons.payments_outlined,
          'Know obligations and resources'),
      LearnTopic('Senior living alone', Icons.home_outlined,
          'Trusted help and emergency contact'),
      LearnTopic('Insurance claim preparation', Icons.folder_open_outlined,
          'Find policies and supporting papers'),
      LearnTopic('Family crisis action checklist', Icons.checklist,
          'Track who does what next'),
    ],
  ),
  LearnBranch(
    id: 'actions',
    name: 'How to Use Tijori.ai',
    icon: Icons.auto_awesome_outlined,
    color: Color(0xFF3479BF),
    soft: Color(0xFFE6F4FF),
    description: 'From a single card to family readiness',
    left: true,
    topics: [
      LearnTopic('Add first asset card', Icons.add_box_outlined,
          'Begin with a bank, property or policy', LearnAction.asset),
      LearnTopic('Add family member', Icons.family_restroom,
          'Invite your support network', LearnAction.family),
      LearnTopic('Create and organize cards', Icons.style_outlined,
          'One record per asset or item', LearnAction.asset),
      LearnTopic('Attach documents', Icons.attach_file,
          'Keep relevant supporting files'),
      LearnTopic('Kya Hai — What exists', Icons.search,
          'Understand what the family has'),
      LearnTopic('Kya Karna Hai — Tasks', Icons.task_alt,
          'Track outstanding actions', LearnAction.task),
      LearnTopic('Kaun Karega — Responsibility', Icons.person_outline,
          'Assign who will do it', LearnAction.task),
      LearnTopic('Kab — Calendar', Icons.event, 'Set dates and reminders',
          LearnAction.task),
      LearnTopic('Risks and action indicators', Icons.warning_amber_rounded,
          'Spot gaps before a crisis'),
      LearnTopic('Share particular cards', Icons.lock_outline,
          'Choose exactly what others see'),
    ],
  ),
  LearnBranch(
    id: 'property',
    name: 'Life Events & Legacy',
    icon: Icons.eco_outlined,
    color: Color(0xFF8A74C9),
    soft: Color(0xFFEEEAFF),
    description: 'Continuity beyond a single generation',
    left: false,
    topics: [
      LearnTopic('Buying a home', Icons.home_outlined,
          'Documents, advisors and loan steps'),
      LearnTopic(
          'Selling a property', Icons.sell_outlined, 'Deeds, taxes and tasks'),
      LearnTopic('Relocation to another city', Icons.local_shipping_outlined,
          'Organize services and records'),
      LearnTopic('Marriage and new family', Icons.favorite_border,
          'Link new family relationships'),
      LearnTopic('Birth of a child', Icons.child_friendly_outlined,
          'Identity, health and benefits'),
      LearnTopic(
          'Studying abroad', Icons.public, 'Records, insurance and contacts'),
      LearnTopic(
          'Retirement', Icons.wb_twilight, 'Benefits, expenses and care'),
      LearnTopic('Starting a business', Icons.business_center_outlined,
          'Company and ownership records'),
      LearnTopic('Estate preparedness', Icons.description_outlined,
          'Wills, nominees and legal papers'),
      LearnTopic('Family recipes and traditions', Icons.restaurant_outlined,
          'Preserve cultural knowledge'),
      LearnTopic('Photos and personal memories', Icons.photo_camera_outlined,
          'Remember loved ones'),
      LearnTopic('Succession responsibilities', Icons.sync_alt,
          'Make handovers easier'),
    ],
  ),
  LearnBranch(
    id: 'security',
    name: 'Privacy & Security',
    icon: Icons.shield_outlined,
    color: Color(0xFF228FBA),
    soft: Color(0xFFE5F6FD),
    description: 'Family-controlled sensitive information',
    left: true,
    topics: [
      LearnTopic('Zero-knowledge architecture', Icons.lock_outline,
          'Designed to keep protected data private'),
      LearnTopic('Selective card sharing', Icons.tune,
          'Different cards visible to different people'),
      LearnTopic('Per-family access', Icons.family_restroom,
          'Separate information by family'),
      LearnTopic('Permissions and trusted roles', Icons.badge_outlined,
          'Define who can view and edit'),
      LearnTopic('Encryption and device keys', Icons.key_outlined,
          'Security design concepts'),
      LearnTopic(
          'No advertisements', Icons.block, 'No ad-driven product experience'),
      LearnTopic('Responsible recovery planning', Icons.restore,
          'Prepare for lost device or access'),
    ],
  ),
  LearnBranch(
    id: 'not',
    name: 'What Tijori.ai Is NOT',
    icon: Icons.block,
    color: Color(0xFFBF637E),
    soft: Color(0xFFFFEDF3),
    description: 'Understand the important boundaries',
    left: false,
    countWord: 'facts',
    topics: [
      LearnTopic('Not a bank or wallet', Icons.account_balance_outlined,
          'Does not hold money or deposits'),
      LearnTopic('Not an investment platform', Icons.show_chart,
          'Does not buy, sell or trade'),
      LearnTopic('Not insurance coverage', Icons.shield_outlined,
          'Does not itself insure assets'),
      LearnTopic(
          'Not a legal advisor', Icons.gavel, 'Does not replace legal advice'),
      LearnTopic('Not a medical service', Icons.medical_services_outlined,
          'Does not diagnose or treat'),
      LearnTopic('Not an emergency helpline', Icons.emergency_outlined,
          'Call appropriate services for urgent help'),
      LearnTopic('Not an asset recovery guarantee', Icons.receipt_long_outlined,
          'Cannot ensure claims or inheritance'),
      LearnTopic('Not a government registry', Icons.account_balance,
          'Does not replace official records'),
      LearnTopic('Not a substitute for a will', Icons.description_outlined,
          'Legal estate planning still matters'),
      LearnTopic('Not an automatic compliance certificate',
          Icons.assignment_outlined, 'Do not assume regulatory certification'),
    ],
  ),
];
