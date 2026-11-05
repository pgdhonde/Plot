// GENERATED from the Tijori.ai Privacy Policy (Google Doc), as written.
// Do not edit by hand: replace the document text and regenerate.

/// One piece of the privacy policy, in reading order.
class PolicyBlock {
  const PolicyBlock._(this.kind, this.text, {this.lead, this.rows = const []});

  const PolicyBlock.title(String text) : this._('title', text);
  const PolicyBlock.meta(String text) : this._('meta', text);
  const PolicyBlock.h2(String text) : this._('h2', text);
  const PolicyBlock.h3(String text) : this._('h3', text);
  const PolicyBlock.p(String text, {String? lead})
      : this._('p', text, lead: lead);
  const PolicyBlock.bullet(String text) : this._('bullet', text);

  /// First row is the header.
  const PolicyBlock.table(List<List<String>> rows)
      : this._('table', '', rows: rows);

  final String kind;
  final String text;

  /// A bold opening, e.g. "1.1 Who we are."
  final String? lead;
  final List<List<String>> rows;
}

const privacyPolicy = <PolicyBlock>[
  PolicyBlock.title('Tijori.ai Privacy Policy'),
  PolicyBlock.meta('Operated by Strategy Shastra Innovations Private Limited (brand: Tijori.ai) Version 1.0 · Effective date: [11.22.26] · Last updated: [11.22.26]'),
  PolicyBlock.h2('Summary'),
  PolicyBlock.p('This summary is provided for convenience. The full policy below governs.'),
  PolicyBlock.bullet('Tijori.ai is a digital vault for family documents and information, intended for use in India only.'),
  PolicyBlock.bullet('Your documents are encrypted on your device before upload. We do not hold your key. We cannot read your documents and cannot recover them if you lose your key.'),
  PolicyBlock.bullet('File names, categories, upload dates and file sizes are not encrypted and are visible to us.'),
  PolicyBlock.bullet('We keep security logs (IP address, timestamps, login attempts and access events) to protect the Service and to comply with law.'),
  PolicyBlock.bullet('We do not sell your Personal Data, display advertising, use analytics or tracking tools, or use your documents to train AI.'),
  PolicyBlock.bullet('You may withdraw consent, and may access, correct or erase your Personal Data, and contact our Grievance Officer, at any time (Sections 10 and 11).'),
  PolicyBlock.h2('1. Introduction, definitions and scope'),
  PolicyBlock.p('Strategy Shastra Innovations Private Limited, a company incorporated in India (“Tijori.ai”, “we”, “us”), operates the Tijori.ai mobile applications, web application and website (together, the “Service”). We determine the purpose and means of processing Personal Data in the Service. We are accordingly a “body corporate” under the IT Act and a “Data Fiduciary” under the DPDP Act.', lead: '1.1 Who we are.'),
  PolicyBlock.p('In this policy: “IT Act” means the Information Technology Act, 2000; “SPDI Rules” means the Information Technology (Reasonable Security Practices and Procedures and Sensitive Personal Data or Information) Rules, 2011; “DPDP Act” means the Digital Personal Data Protection Act, 2023; “DPDP Rules” means the Digital Personal Data Protection Rules, 2025; “Personal Data” means any data about an individual who is identifiable by or in relation to that data; “Sensitive Personal Data or Information” has the meaning given in the SPDI Rules and includes passwords and financial information; “you” means a user of the Service, including a parent who creates a child account; and “Vault” means the records and documents you store through the Service.', lead: '1.2 Definitions.'),
  PolicyBlock.p('The Service is intended for and offered to users in India. It is not intended for use outside India.', lead: '1.3 Territorial scope.'),
  PolicyBlock.p('The IT Act and the SPDI Rules apply to our processing of your Personal Data now. The DPDP Act and the DPDP Rules will apply as each provision comes into force. Their provisions on notice, consent, security safeguards, breach intimation, retention and the rights. Nothing in this policy limits any right you have under applicable law.', lead: '1.4 Applicable law.'),
  PolicyBlock.p('This policy should be read with the Terms of Service. Acceptance of the Terms and consent to a purpose of processing are separate acts. We seek each consent separately, and you may use the core Service without giving optional consents, such as consent to marketing.', lead: '1.5 Relationship with the Terms of Service.'),
  PolicyBlock.h2('2. Personal Data we process and why'),
  PolicyBlock.p('The table below lists each category of Personal Data we process, the specific purpose of the processing and its lawful ground.'),
  PolicyBlock.table([
      ['Category', 'Data', 'Purpose', 'Lawful ground'],
      ['Account and sign-in', 'Email address, password hash, one-time passwords (OTP), passkey data, account status', 'To create, secure and administer your account and authenticate you', 'Your consent'],
      ['Vault documents', 'The documents and records you upload, encrypted on your device before upload', 'To store, retrieve, download, export, share and delete your records', 'Your consent'],
      ['Vault metadata (not encrypted)', 'File names, categories, upload dates and file sizes', 'To display, organise and retrieve your records', 'Your consent'],
      ['Financial Readiness Score', 'The categories of documents you have uploaded, and the resulting score', 'To calculate and display the score and generic prompts', 'Your separate, optional consent'],
      ['Family sharing', 'Invitations, sender and recipient accounts, records shared, permissions (view, download, reshare), changes and revocations', 'To operate the sharing features you choose to use', 'Your consent'],
      ['Child accounts', 'Parent account link, child account details, the parent’s declaration and consent', 'To provide child accounts through a paid parent account', 'The parent’s consent (Section 6)'],
      ['Payment and subscription', 'Transaction ID, payment status, plan and billing records. Payments are processed by Razorpay.', 'To collect payment, administer your subscription and keep records required by tax and accounting law', 'Your consent; legal obligation'],
      ['Security logs', 'IP address, timestamps, login attempts and access events', 'To secure the Service, detect and investigate incidents, and comply with the CERT-In Directions and other law', 'Legal obligation'],
      ['Consent records', 'The purpose, notice version, your choice, the time and any withdrawal', 'To record and honour your choices and demonstrate compliance', 'Legal obligation'],
      ['Communications', 'Messages you send us and our replies', 'To respond to support requests, privacy requests and complaints', 'Your consent'],
      ['Marketing choice', 'Your opt-in or opt-out', 'To send marketing messages only if you opt in', 'Your optional consent'],
  ]),
  PolicyBlock.h3('2.1 Financial Readiness Score'),
  PolicyBlock.p('The score is calculated by fixed rules and the categories of documents you have uploaded. It does not read the contents of your documents. It is stored with your account and recalculated when you request. It is visible only to you and is not shared through family sharing. It is an informational tool only. It is not a credit score and is not financial, tax, insurance or legal advice. We do not make any decision about you that has legal or similarly significant effect solely by automated means.'),
  PolicyBlock.h3('2.2 What we do not do'),
  PolicyBlock.bullet('We do not sell your Personal Data.'),
  PolicyBlock.bullet('We do not display advertising or build advertising profiles.'),
  PolicyBlock.bullet('We do not use analytics, crash-reporting or tracking tools, and we do not send push notifications.'),
  PolicyBlock.bullet('We do not use your Vault documents to train AI and do not send them to any AI service.'),
  PolicyBlock.h3('2.3 Technologies on the web application'),
  PolicyBlock.p('The web application uses only technologies that are strictly necessary to keep you signed in and to secure your session. We do not use cookies or similar technologies for analytics, advertising or tracking.'),
  PolicyBlock.h2('3. Consent and lawful grounds'),
  PolicyBlock.p('We process Personal Data (a) with your consent, given in accordance with the SPDI Rules and, the DPDP Act and DPDP Rules; or (b) where applicable law permits or requires processing without consent, including to comply with a legal obligation or lawful order and to keep records required by tax and accounting law.', lead: '3.1 Lawful grounds.'),
  PolicyBlock.p('We present this policy before we request consent. We then request consent for each purpose separately, by an affirmative action (a tick box). Consent is not bundled with acceptance of the Terms of Service, and is not a condition of the Service except for processing that is necessary to provide the core Service.', lead: '3.2 How we obtain consent.'),
  PolicyBlock.p('We collect Sensitive Personal Data or Information, such as passwords and financial information, only for a lawful purpose connected with the Service and only where the collection is necessary for that purpose. Before collection we inform you of the fact of collection, its purpose, the intended recipients, and our name and address (Section 11). You may decline to provide the information or withdraw your consent, in which case we may be unable to provide the feature that depends on it.', lead: '3.3 Sensitive Personal Data or Information.'),
  PolicyBlock.p('You may withdraw any consent at any time in Privacy & Data Controls in the app, or by writing to our Grievance Officer. Withdrawal does not affect processing carried out before withdrawal. If a feature depends on the consent you withdraw, it may stop working. Withdrawal does not by itself delete your Vault. To delete your data, use the deletion controls (Section 8).', lead: '3.4 Withdrawal of consent.'),
  PolicyBlock.p('We use Personal Data only for the purposes stated in this policy. Before we use it for a new purpose, we will inform you and, where required, obtain fresh consent.', lead: '3.5 Purpose limitation.'),
  PolicyBlock.h2('4. Encryption and security'),
  PolicyBlock.p('Your documents are encrypted on your device before upload. The decryption key is generated on your device and remains under your control. We do not hold your key and have no master key or administrator override. We cannot read, edit or recover the contents of your encrypted documents.', lead: '4.1 Client-side encryption.'),
  PolicyBlock.p('The following are not encrypted and are visible to us: file names, categories, upload dates and file sizes. File names and categories may reveal the nature of a record (for example, a will or a medical report). You may wish to use neutral file names. We also hold your account data, sharing information, Financial Readiness Score and security logs.', lead: '4.2 Information that is not encrypted.'),
  PolicyBlock.p('If you lose your key and have no other copy, your encrypted documents are permanently lost. Resetting your password does not restore them. We cannot recover them.', lead: '4.3 Loss of your key.'),
  PolicyBlock.p('We implement reasonable security practices and procedures as required by Rule 8 of the SPDI Rules and, once they apply, the reasonable security safeguards required by the DPDP Act and DPDP Rules, including encryption, access controls and security logging. No system is completely secure. Risks remain, including lost or infected devices, stolen credentials and software faults.', lead: '4.4 Security practices.'),
  PolicyBlock.p('You must keep your device, password and key secure, must not disclose your key to any other person, and must review sharing permissions before granting access.', lead: '4.5 Your responsibilities.'),
  PolicyBlock.h2('5. Family sharing and other people’s information'),
  PolicyBlock.p('You may share selected records with persons you choose. A recipient must hold an account and accept your invitation. You determine what each recipient may do: view, download or reshare.', lead: '5.1 Sharing.'),
  PolicyBlock.p('If you permit resharing, the recipient may share the record further. You are responsible for choosing recipients and permissions with care.', lead: '5.2 Resharing.'),
  PolicyBlock.p('You may change or withdraw a recipient’s access at any time. Revocation ends access through the Service. It does not remove copies that a recipient has already downloaded, printed, photographed or reshared.', lead: '5.3 Revocation.'),
  PolicyBlock.p('If the account that shared a record is deleted, recipients can no longer access that record through the Service. Copies already saved outside the Service are not affected.', lead: '5.4 Deletion of the sharing account.'),
  PolicyBlock.p('Before you upload or share information about another individual, you must ensure that you are entitled to do so. Being a relative, or holding a document, does not by itself give you that entitlement. If you are not a user of the Service but believe that your Personal Data has been uploaded to it, you may contact our Grievance Officer (Section 11).', lead: '5.5 Information about other individuals.'),
  PolicyBlock.h2('6. Children’s accounts'),
  PolicyBlock.p('A child account (for a person under 18 years of age) can be created only through a paid parent account. The parent declares the relationship to the child and gives consent to the processing of the child’s Personal Data. The parent may view, manage and delete the child account.', lead: '6.1 Child accounts.'),
  PolicyBlock.p('We do not undertake tracking or behavioural monitoring of children or targeted advertising directed at children. Security logs for child accounts are used only for security and legal compliance. A child’s documents are encrypted in the same way as any other account (Section 4).', lead: '6.2 Restrictions.'),
  PolicyBlock.p('We may choose to introduce the verification of the parent’s identity and the verifiable parental consent required by the DPDP Rules before or after the DPDP Act’s provisions on children’s data take effect on 13 May 2027.', lead: '6.3 Verification.'),
  PolicyBlock.h2('7. Disclosure, service providers and transfers'),
  PolicyBlock.p('Razorpay processes payments and handles your payment details under its own privacy policy. We receive the transaction information listed in Section 2.', lead: '7.1 Payment provider.'),
  PolicyBlock.p('We distribute the Service through the Google Play Store and the Apple App Store. They process the information needed to install, update and pay for the application under their own policies. We do not send them your Vault data.', lead: '7.2 App stores.'),
  PolicyBlock.p('We store and process your Personal Data on servers located in India, using [name of hosting or database provider and location]. That provider processes your encrypted files and metadata on our behalf and under our instructions.', lead: '7.3 Hosting and infrastructure.'),
  PolicyBlock.p('Recipients you choose receive the records you share, as described in Section 5.', lead: '7.4 Persons you share with.'),
  PolicyBlock.p('We do not sell your Personal Data. We disclose Sensitive Personal Data or Information to a third party only with your prior consent, except where disclosure to a Government agency is required by law for verification of identity or for the prevention, detection, investigation or prosecution of offences, or is required by a court order or other lawful authority. We can disclose only what we hold. We cannot disclose the contents of your encrypted documents because we cannot read them.', lead: '7.5 No sale; disclosure of Sensitive Personal Data or Information.'),
  PolicyBlock.p('We do not ourselves transfer your Personal Data outside India.', lead: '7.6 Transfers.'),
  PolicyBlock.h2('8. Retention and deletion'),
  PolicyBlock.p('We retain Personal Data only for the periods stated below, or as long as the law requires.'),
  PolicyBlock.table([
      ['Data', 'Retention period'],
      ['Account data, Vault documents, metadata and Financial Readiness Score', 'Until you delete them or delete your account. We do not currently keep backups of Vault data.'],
      ['Security logs', 'One year from the date of each log entry, then deleted. In accordance with DPDP Rules. Logs are kept in India.'],
      ['Billing and transaction records', '72 months (six years) from the due date of the annual GST return for the relevant year (Section 36, CGST Act, 2017), or longer where an appeal or tax proceeding is pending or another law requires'],
      ['Consent and withdrawal records', 'For the life of your account and one year after it is closed'],
      ['Email address after account deletion', 'Only as needed to maintain the records above'],
      ['Expired subscriptions', 'Your account becomes read-only. Your data is kept until you delete it or, if you do not sign in for [24 months] after expiry, until we delete it after giving you at least [30 days’] notice by email. Expiry of a subscription is not a request for deletion.'],
  ]),
  PolicyBlock.h3('Deletion of Vault Records and Accounts'),
  PolicyBlock.p('You may delete individual vault records or request deletion of your Tijori.ai account using the deletion controls made available through the Service. When you delete an individual record, it is removed from active storage in accordance with the Service’s deletion process. Account deletion initiates the deletion of the associated encrypted vault data and other information eligible for deletion, subject to any retention required or permitted by applicable law.'),
  PolicyBlock.p('Deletion of encrypted vault data does not necessarily mean that every item of information associated with your account is deleted at the same moment. Certain account, consent, security-log, billing or transaction information may be retained for the periods described in this Policy where necessary for security, dispute resolution, legal compliance or accounting purposes. We will not retain personal data for longer than is necessary for the applicable purpose, subject to applicable legal requirements.'),
  PolicyBlock.p('Deletion does not remove copies held outside the Service by you or by persons with whom you shared records.', lead: 'Copies outside the Service.'),
  PolicyBlock.h2('9. Security incidents and personal data breaches'),
  PolicyBlock.p('We maintain procedures to identify, assess and respond to security incidents. If a personal data breach occurs, we will report it to CERT-In.', lead: '9.1 Reporting.'),
  PolicyBlock.p('Our notice to you will describe what happened, the Personal Data that may be affected, the likely consequences, the measures we have taken and the steps you can take to protect yourself.', lead: '9.2 Content of our notice.'),
  PolicyBlock.p('Because we cannot read encrypted documents, we may be unable to determine what an affected document contained. We will say so where that is the case.', lead: '9.3 Encrypted documents.'),
  PolicyBlock.p('If you believe that your key, password or device has been compromised, you should change your password, review your sharing permissions and contact us.', lead: '9.4 Compromise on your side.'),
  PolicyBlock.h2('10. Your rights'),
  PolicyBlock.p('Subject to applicable law, you have the right to:', lead: '10.1 Your rights.'),
  PolicyBlock.bullet('obtain a summary of the Personal Data we process about you and of our processing activities;'),
  PolicyBlock.bullet('review, correct, complete and update your Personal Data;'),
  PolicyBlock.bullet('request erasure of your Personal Data;'),
  PolicyBlock.bullet('withdraw your consent (Section 3.4);'),
  PolicyBlock.bullet('have your grievance redressed (Section 11); and'),
  PolicyBlock.p('You can view and correct your account details, download or export records, delete records or your account, and withdraw marketing consent in the app. For any other request, write to our Grievance Officer. We may ask you to verify your identity before acting. We cannot correct the contents of your encrypted documents ourselves, but you may edit and re-upload them. If you act for another person, we may ask you to prove your authority.', lead: '10.2 How to exercise them.'),
  PolicyBlock.p('We will resolve your grievance within one calendar month of receiving it.', lead: '10.3 Time limits.'),
  PolicyBlock.p('You must not impersonate another person, furnish false information or make a false or frivolous grievance.', lead: '10.4 Your duties.'),
  PolicyBlock.p('On request we will provide this notice in English or in any language listed in the Eighth Schedule to the Constitution of India.', lead: '10.5 Language.'),
  PolicyBlock.h2('11. Grievance Officer and contact'),
  PolicyBlock.p('For privacy requests, complaints or questions, contact:'),
  PolicyBlock.p('Prashant Dhonde Data Protection Officer and Grievance Officer Strategy Shastra Innovations Private Limited (Tijori.ai) Email: founder@tijori.ai'),
  PolicyBlock.p('Please do not send your password, key or unnecessary copies of documents.'),
  PolicyBlock.h2('12. Changes to this policy'),
  PolicyBlock.p('We may amend this policy to reflect changes to the Service or to applicable law, and will revise the “Last updated” date. We will inform you in the app or by email of any material change before it takes effect. Where the law requires fresh consent, we will obtain it before the change takes effect. A new feature that processes your Personal Data differently will have its own notice and consent before it launches.'),
];
