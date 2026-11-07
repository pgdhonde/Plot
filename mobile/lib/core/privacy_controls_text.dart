// Text of Account → Privacy & Data Controls, from the product owner's
// "Privacy & Data Controls" document (sections A–G), word for word except
// for sentences written as notes to the team, which are left out.

/// One piece of a section: a heading, a paragraph (optionally starting with
/// a bold lead-in) or a bullet.
class ControlBlock {
  const ControlBlock.h(this.text)
      : kind = 'h',
        lead = null;
  const ControlBlock.p(this.text, {this.lead}) : kind = 'p';
  const ControlBlock.bullet(this.text)
      : kind = 'bullet',
        lead = null;

  final String kind;
  final String text;
  final String? lead;
}

/// A section of Privacy & Data Controls.
class ControlSection {
  const ControlSection({
    required this.title,
    required this.subtitle,
    required this.heading,
    required this.blocks,
  });

  /// As listed on the Privacy & Data Controls page.
  final String title;
  final String subtitle;

  /// The page's own heading.
  final String heading;
  final List<ControlBlock> blocks;
}

const privacyControlSections = <ControlSection>[
  ControlSection(
    title: 'Data we process',
    subtitle: 'What information is stored and handled',
    heading: 'Your data in Tijori.ai',
    blocks: [
      ControlBlock.p(
          'Tijori.ai helps you organise important personal, family and '
          'financial information in a digital vault. The information '
          'processed depends on what you provide, how you use the service and '
          'which features you access.'),
      ControlBlock.h('Information you may add to your vault'),
      ControlBlock.bullet(
          'Financial information, including bank accounts, investments, '
          'transactions and pending payments.'),
      ControlBlock.bullet(
          'Assets and liabilities, including property, vehicles and loans.'),
      ControlBlock.bullet('Insurance, legal evidence and important documents.'),
      ControlBlock.bullet(
          'Personal, family, contact, employment and business information.'),
      ControlBlock.bullet(
          'Photos, family records and other information you choose to store.'),
      ControlBlock.h('Account and service information'),
      ControlBlock.p(
          'Tijori.ai processes account information needed to operate your '
          'account, including your email address and authentication-related '
          'information.'),
      ControlBlock.h('Hosting and service providers'),
      ControlBlock.p(
          'Tijori.ai uses hosting infrastructure provided by Render. Depending '
          'on the configuration and service involved, providers may process '
          'information needed to deliver, secure or support their services.'),
      ControlBlock.h('Encryption'),
      ControlBlock.p(
          'Vault records are designed to be stored in encrypted form. The '
          'precise information accessible to Tijori.ai, its service providers '
          'and support personnel depends on the encryption implementation and '
          'the type of information involved. Account and service metadata may '
          'be treated differently from encrypted vault contents.'),
      ControlBlock.p(
          'For more information about purposes, recipients and retention, see '
          'our Privacy Notice.'),
    ],
  ),
  ControlSection(
    title: 'Why we process it',
    subtitle: 'How your information is used',
    heading: 'Why we use your information',
    blocks: [
      ControlBlock.p('We use information as necessary to:'),
      ControlBlock.bullet(
          'Provide the vault: store, organise and display the information you '
          'choose to add.'),
      ControlBlock.bullet(
          'Secure your account: support sign-in, authentication and account '
          'protection.'),
      ControlBlock.bullet(
          'Enable sharing: carry out sharing instructions and permissions you '
          'configure.'),
      ControlBlock.bullet(
          'Provide account controls: process your requests to download, update '
          'or delete information, to the extent supported by the service.'),
      ControlBlock.bullet(
          'Provide support and meet legal obligations: respond to enquiries, '
          'address security issues and retain information where applicable '
          'law requires it.'),
      ControlBlock.p(
          'Tijori.ai’s current stated product design does not use vault '
          'content for AI processing, advertising, profiling or analytics.'),
      ControlBlock.p(
          'The applicable legal basis or grounds for processing depend on the '
          'purpose, jurisdiction and circumstances. Please refer to the '
          'Privacy Notice for the relevant details.'),
    ],
  ),
  ControlSection(
    title: 'People you have authorised',
    subtitle: 'Review invited people and their access',
    heading: 'People you have authorised',
    blocks: [
      ControlBlock.p(
          'This section is intended to help you review people you have '
          'invited to access information through Tijori.ai.'),
      ControlBlock.p('Where available, it should show:'),
      ControlBlock.bullet('The recipient’s account or contact identifier.'),
      ControlBlock.bullet('Their role and invitation status.'),
      ControlBlock.bullet('The records or categories shared with them.'),
      ControlBlock.bullet('Whether viewing, downloading has been permitted.'),
      ControlBlock.bullet(
          'The date of the invitation or latest permission change.'),
      ControlBlock.p(
          'a recipient must accept an invitation and have their own Tijori.ai '
          'account before receiving access, according to the current sharing '
          'design.',
          lead: 'Invitations:'),
      ControlBlock.p(
          'only share information with people you intend to authorise. Before '
          'sharing information about another person, consider whether you '
          'have the authority to disclose it.',
          lead: 'Review access carefully:'),
    ],
  ),
  ControlSection(
    title: 'Sharing permissions',
    subtitle: 'Choose who can view or download',
    heading: 'Control what you share',
    blocks: [
      ControlBlock.p(
          'Tijori.ai’s sharing design allows permissions to be assigned to '
          'particular records or categories. The available permission types '
          'include viewing, downloading.'),
      ControlBlock.p('Before granting access, review:'),
      ControlBlock.bullet('Who will receive access.'),
      ControlBlock.bullet('What information is included.'),
      ControlBlock.bullet('Which actions the recipient is allowed to perform.'),
      ControlBlock.p(
          'where the sharing controls support it, revocation is intended to '
          'stop future access through Tijori.ai. It may not remove information '
          'that a recipient has already downloaded, copied, photographed or '
          'reshared outside the platform.',
          lead: 'Revoking access:'),
    ],
  ),
  ControlSection(
    title: 'Download your data',
    subtitle: 'Export available records and files',
    heading: 'Download your data',
    blocks: [
      ControlBlock.p(
          'You can use the available self-service export feature to download '
          'information from your Tijori.ai account.'),
      ControlBlock.p('The export options identified for the product are:'),
      ControlBlock.bullet('Original files.'),
      ControlBlock.bullet('PDF files.'),
      ControlBlock.p(
          'Export availability is subject to the records and permissions '
          'supported by the export feature.'),
      ControlBlock.p(
          'An export may contain sensitive financial, personal or family '
          'information. Store it securely and share it only with people you '
          'trust.',
          lead: 'Protect your downloaded files.'),
    ],
  ),
  ControlSection(
    title: 'Correct your information',
    subtitle: 'Update details or request a correction',
    heading: 'Correct your information',
    blocks: [
      ControlBlock.h('Vault records'),
      ControlBlock.p(
          'The current product design allows users to edit encrypted vault '
          'records. Changes to encrypted records must be handled through the '
          'product’s supported encryption workflow.'),
      ControlBlock.h('Account information'),
      ControlBlock.p(
          'You can use the available self-service controls to correct account '
          'information where those fields are editable.'),
      ControlBlock.h('Information about another person'),
      ControlBlock.p(
          'If a record contains information about someone else, the record '
          'owner may be able to edit it. A person who believes that '
          'information about them is inaccurate or should no longer be held '
          'should contact Tijori.ai through the designated privacy or support '
          'channel.'),
      ControlBlock.p(
          'Requests involving another person’s information may require '
          'verification and review before action is taken.'),
    ],
  ),
  ControlSection(
    title: 'Delete your account',
    subtitle: 'Review the consequences before requesting deletion',
    heading: 'Delete your account',
    blocks: [
      ControlBlock.p(
          'You may initiate an account-deletion request through the available '
          'in-app control or by contacting Tijori.ai support.'),
      ControlBlock.h('Before you proceed'),
      ControlBlock.bullet('Export any information you wish to keep.'),
      ControlBlock.bullet(
          'Review any information you have shared with other users.'),
      ControlBlock.bullet(
          'Make sure you understand the consequences for your own access and '
          'any family or shared records.'),
      ControlBlock.h('Permanent deletion'),
      ControlBlock.p(
          'Account deletion is intended to be permanent, and restoration is '
          'not currently offered under the stated product design.'),
      ControlBlock.p(
          'Some information may need to be retained where applicable law '
          'requires it or where another lawful basis applies.'),
      ControlBlock.p('Please review the deletion confirmation carefully before '
          'proceeding.'),
    ],
  ),
];
