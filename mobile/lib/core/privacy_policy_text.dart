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
  PolicyBlock.meta(
      'Operated by Strategy Shastra Innovations Private Limited (brand: Tijori.ai) Version 1.4 · Last revised 27 December 2026 · Effective from 27 December 2026.'),
  PolicyBlock.h2('In short'),
  PolicyBlock.bullet(
      'Tijori.ai is a digital vault for family documents and information. It is intended for people aged 18 and over, in India.'),
  PolicyBlock.bullet(
      'Your documents are encrypted on your device before they are uploaded. We cannot access them, and we cannot recover them if you lose your key.'),
  PolicyBlock.bullet(
      'Some details about your vault (categories, upload dates and file sizes) are not encrypted.'),
  PolicyBlock.bullet(
      'Our app and database are hosted on Render, and our database is in Singapore. Your data is stored outside India.'),
  PolicyBlock.bullet(
      'Paid plans are bought through Google Play on Android or the App Store on iPhone. Google or Apple handles the payment; we never see your card, UPI or bank details. If your plan ends, records beyond your plan become view-only for 30 days and are then permanently deleted, and we remind you before that happens.'),
  PolicyBlock.bullet(
      'Our hosting provider takes backups automatically. Data you delete can stay in a backup for up to seven days.'),
  PolicyBlock.bullet('We keep security logs and send app notifications.'),
  PolicyBlock.bullet(
      'We do not sell your Personal Data, show advertising, use analytics tools, or use your documents to train AI.'),
  PolicyBlock.bullet(
      'You can withdraw consent, and access, correct or delete your data, and contact our Grievance Officer, at any time.'),
  PolicyBlock.h2('Notice'),
  PolicyBlock.p(
      'Strategy Shastra Innovations Private Limited (“Tijori.ai”, “we”, “us”) provides this Privacy Policy to describe how we collect, use, transfer, store, secure and protect Personal Data in connection with the Tijori.ai mobile apps, web app and website (together, the “Service”). “Personal Data” means any data about an individual who is identifiable by or in relation to that data. This policy also describes how you can access and control your Personal Data, and how to complain.'),
  PolicyBlock.p(
      'We are a “body corporate” under the Information Technology Act, 2000 (the “IT Act”) and a “Data Fiduciary” under the Digital Personal Data Protection Act, 2023 (the “DPDP Act”). The IT Act and the Information Technology (Reasonable Security Practices and Procedures and Sensitive Personal Data or Information) Rules, 2011 (the “SPDI Rules”) apply to us now. The DPDP Act and the Digital Personal Data Protection Rules, 2025 (the “DPDP Rules”) will apply as each provision comes into force. Nothing in this policy limits any right you have under law.'),
  PolicyBlock.p(
      'The Service is intended for people in India. This policy should be read with our Terms of Service. Accepting the Terms and consenting to a use of your data are separate steps.'),
  PolicyBlock.h2('How we collect and use your data'),
  PolicyBlock.p(
      'Tijori.ai processes three kinds of user data to deliver the Service: (i) Vault Data, (ii) Vault Details and (iii) Administrative Data.'),
  PolicyBlock.h3('(i) Vault Data'),
  PolicyBlock.p(
      'Vault Data is the content of the documents and records you store: files, photos, and the information you enter in records. It may include Personal Data about you and about other people, such as financial, health, identity and family information. Vault Data is encrypted on your device, using a key that stays under your control, before it is uploaded. Tijori.ai cannot access Vault Data. You can add, change and delete Vault Data at any time.'),
  PolicyBlock.h3('(ii) Vault Details'),
  PolicyBlock.p(
      'Vault Details are the information needed to display and organise your vault: record titles and types, categories, the names, email addresses and relationships of people you add. Vault meta data is not encrypted; Vault content is encrypted. File names and categories can reveal what a record is, for example a will or a medical report. Use neutral file names if this matters to you. We use Vault Details to display, organise and retrieve your records, and we keep them until you delete them.'),
  PolicyBlock.h3('(iii) Administrative Data'),
  PolicyBlock.p(
      'Administrative Data is the information we hold about your account and your use of the Service.'),
  PolicyBlock.table([
    ['Administrative Data', 'Includes', 'Why we use it', 'Basis'],
    [
      'Account and sign-in',
      'Email address, password, name (stored only in hashed form) and the one-time email codes used when you sign up',
      'To create and secure your account and sign you in',
      'Your consent'
    ],
    [
      'Sharing records',
      'Invitations, who shared with whom, which records, permissions and changes',
      'To run the sharing you choose',
      'Your consent'
    ],
    [
      'Local sorting results',
      'The category assigned to a document',
      'To organise your documents',
      'Your separate, optional consent'
    ],
    [
      'App notification data',
      'Device token and notification settings',
      'To send app notifications to your device',
      'Your consent'
    ],
    [
      'Security logs',
      'IP address, timestamps, login attempts and access events',
      'To protect the Service, investigate incidents and meet security and legal requirements, including those of CERT-In',
      'Legal obligation'
    ],
    [
      'Consent records',
      'The purpose, notice version, your choice, the time and any withdrawal',
      'To record and honour your choices and show compliance',
      'Legal obligation'
    ],
    [
      'Plans and purchases',
      'Your plan, trial dates, subscription status, renewal and end dates, a one-way code made from Google Play’s or Apple’s purchase reference, whether an Apple plan is your own purchase or shared with you through Apple Family Sharing, and your choices of records to keep',
      'To provide the plan you chose, apply its limits, send plan reminders, and cancel your Google Play subscription if you delete your account',
      'Your consent'
    ],
    [
      'Support messages',
      'What you send us and our replies',
      'To help you and handle privacy requests',
      'Your consent'
    ],
    [
      'Marketing preferences',
      'Your opt-in or opt-out',
      'To send promotional messages only if you opt in',
      'Your optional consent'
    ]
  ]),
  PolicyBlock.h3('What we do not do'),
  PolicyBlock.bullet('We do not sell your Personal Data.'),
  PolicyBlock.bullet(
      'We do not show advertising or build advertising profiles.'),
  PolicyBlock.bullet(
      'We do not use analytics, crash-reporting or tracking tools.'),
  PolicyBlock.bullet(
      'We do not use your Vault Data to train AI and do not send it to any AI service.'),
  PolicyBlock.bullet(
      'We do not see or store your card, UPI or bank payment details. Payments for plans are handled by Google Play or Apple.'),
  PolicyBlock.h3('Plans and payments'),
  PolicyBlock.p(
      'A new account starts with a free trial. After that you can stay on the Free plan or buy a yearly plan in the Tijori.ai app for Android or iPhone. Each plan has limits on what you can keep, such as which record categories, how many records and how much storage.',
      lead: 'Free trial and plans.'),
  PolicyBlock.p(
      'On Android, plans are sold as Google Play subscriptions; Google processes the payment under the Google Play Terms of Service and Google’s Privacy Policy. On iPhone, plans are sold as App Store subscriptions; Apple processes the payment under Apple’s Media Services Terms and Conditions and Apple’s Privacy Policy. Google or Apple, not Tijori.ai, receives your payment details. On the web you can see your plan but not buy one. A plan bought on one device works on all of them.',
      lead: 'How you pay.'),
  PolicyBlock.p(
      'When you buy a plan, the app sends us the store’s purchase reference (signed by Apple, on iPhone), and our server checks it directly with Google or Apple. We keep:',
      lead: 'What we receive and keep.'),
  PolicyBlock.bullet(
      'which plan you bought, its status (active, cancelled or expired), its renewal and end dates, and whether it renews automatically;'),
  PolicyBlock.bullet(
      'a one-way code made from the store’s purchase reference, not the reference itself, so the record can’t be used to act on your purchase;'),
  PolicyBlock.bullet(
      'for an Apple plan, whether you bought it or it is shared with you through Apple Family Sharing, and whether it is a real or a test purchase;'),
  PolicyBlock.bullet(
      'your trial dates, and whether you have chosen which records to keep.'),
  PolicyBlock.p(
      'We give Google or Apple a code made from your account so that a purchase counts only for the account that bought it. It is not your name, email address or account ID. Google or Apple tells our server when a subscription renews, is cancelled, refunded or put on hold, or, for Apple, when a shared plan stops being shared.'),
  PolicyBlock.p(
      'A plan bought on iPhone can be shared with the members of the buyer’s Apple family group. Each family member who uses Tijori.ai gets the plan on their own Tijori.ai account. Their records stay private to them; sharing a plan does not share any records. Apple tells us when a plan is shared with an account, and when it stops being shared, for example when someone leaves the family group. The plan then ends on that account, and the rules under “When a plan ends or gets smaller” apply. We don’t learn who else is in the Apple family group.',
      lead: 'Apple Family Sharing.'),
  PolicyBlock.p(
      'If your trial or plan ends, or you move to a smaller plan, anything beyond your new plan becomes view-only for 30 days. During that time you can open, download and delete it, choose which records to keep, or subscribe again. After 30 days, records and files beyond your plan are permanently deleted. Deleted records can then be recovered only from our hosting provider’s backups, for up to seven days, as described under Retention and deletion. Before this happens, we tell you in the app, by email and by app notification:',
      lead: 'When a plan ends or gets smaller.'),
  PolicyBlock.bullet('when the 30 days start;'),
  PolicyBlock.bullet('7 days before the end;'),
  PolicyBlock.bullet('1 day before the end.'),
  PolicyBlock.p(
      'Members of your family and people you have shared affected records with are told the deletion date. These messages contain counts only, never the contents of your records.'),
  PolicyBlock.p(
      'You can download your records and documents at any time from Account → Download my data. The file is built and decrypted on your device; nothing extra is sent to us.',
      lead: 'Download my data.'),
  PolicyBlock.p(
      'You can cancel your subscription at any time: in Google Play for a plan bought on Android, or in your iPhone’s Settings (your name → Subscriptions) for a plan bought on iPhone. Your plan then keeps working until the end of the period you’ve paid for. Refunds follow Google Play’s or Apple’s refund policy; Tijori.ai doesn’t give refunds itself. If you delete your Tijori.ai account in the Android app, we cancel your Google Play subscription for you before deleting it, so you are not charged again. If you delete your account on the web, or we can’t cancel it, the app tells you how to cancel it yourself in Google Play. Apple doesn’t let us cancel an App Store subscription, so if you bought your plan on iPhone, please cancel it in your iPhone’s Settings before or after deleting your account; the app shows you how. Deleting your account does not give a refund.',
      lead: 'Cancelling and refunds.'),
  PolicyBlock.h3('Website and web app'),
  PolicyBlock.p(
      'The web app uses only technologies that are strictly necessary to keep you signed in and secure. We do not use cookies or similar technologies for analytics or advertising.'),
  PolicyBlock.h2('Sharing records with other people'),
  PolicyBlock.p(
      'You can share selected records with people you choose. A recipient needs a Tijori.ai account and must accept your invitation. View is the default.'),
  PolicyBlock.p(
      'You can change or remove a recipient’s access at any time. This ends access through the Service. We have no control over copies a recipient has downloaded, printed, photographed or shared, and we cannot remove them. If you delete your account, your shares end. Recipients can also decline an invitation, block a sender and remove a share from their own account.'),
  PolicyBlock.p(
      'Before you upload or share information about another person, make sure you are entitled to. Being a relative, or holding a document, does not by itself give you that entitlement. If you are not a user but believe your Personal Data has been uploaded, contact our Grievance Officer.'),
  PolicyBlock.h2('Partners and your Tijori ID'),
  PolicyBlock.p(
      'Every Tijori account has a Tijori ID, created automatically when you set up your account. You can give it to firms such as your CA or insurer so they can ask to connect with you. A firm can send you documents only after you accept its request, and nothing is saved to your vault until you approve it. Your Tijori ID doesn’t change, but you can pause partner requests at any time in Partners; while paused, no firm can connect with you or send you anything.',
      lead: 'Your Tijori ID.'),
  PolicyBlock.p(
      'You can choose to share records and files with a firm you are connected to, either on your own or when the firm asks. Before anything is shared, you see what will be shared, the purpose and how long the firm can see it (7, 30 or 90 days). Your phone encrypts a fresh copy to the firm’s key, so only that firm can open it. Tijori.ai cannot. We confirm each firm’s key before you can share with it, and the app warns you if it changes. We record your consent, and we log each time the firm opens a share or downloads a file. You can see this log in Partners. You can stop sharing at any time. When you stop, or when the access period ends, we delete the shared copy from our servers. A firm may already have downloaded a copy, and what it keeps is governed by its own terms and the law. We keep the record of what was shared and the access log for 12 months after a share ends, then delete them.',
      lead: 'Sharing with a firm.'),
  PolicyBlock.h2('Your choices and access'),
  PolicyBlock.p(
      'Here is how to exercise your rights to access and control your Personal Data.'),
  PolicyBlock.h3('Consent'),
  PolicyBlock.p(
      'We ask for your consent before we process your Personal Data, one purpose at a time, using a box you tick yourself. Nothing is pre-ticked. Accepting the Terms of Service is separate from consenting to the use of your data. Where the SPDI Rules treat data as sensitive, such as passwords and financial information, we tell you before we collect it why we collect it, who receives it, and our name and address. You can decline to give it or withdraw your consent, in which case a feature that depends on it may stop working.'),
  PolicyBlock.p(
      'You can withdraw consent at any time in Privacy & Data Controls in the app, or by writing to our Grievance Officer. Withdrawing is as easy as giving consent. It does not affect processing carried out before you withdrew, and it does not delete your vault. The core consent for running your account can be withdrawn only by deleting your account.'),
  PolicyBlock.h3('Marketing preferences'),
  PolicyBlock.p(
      'We send promotional messages only if you opt in. You can change your choice in Privacy & Data Controls or by contacting us, and we stop within 24 hours. Service messages, such as sign-up codes and security alerts, are not marketing and continue while you have an account.'),
  PolicyBlock.h3('Accessing, correcting and deleting your Personal Data'),
  PolicyBlock.p(
      'You can view, correct and delete your records and delete your account in the app at any time. For any other request, contact our Grievance Officer. We verify your identity before acting. We cannot correct the contents of your encrypted documents ourselves. You can edit and re-upload them.'),
  PolicyBlock.h3('Your rights'),
  PolicyBlock.p('Subject to applicable law, you have the right to:'),
  PolicyBlock.bullet(
      'obtain a summary of the Personal Data we process about you and our processing of it;'),
  PolicyBlock.bullet('correct, complete and update your Personal Data;'),
  PolicyBlock.bullet('ask for erasure of your Personal Data;'),
  PolicyBlock.bullet('withdraw your consent;'),
  PolicyBlock.bullet('have your grievance redressed'),
  PolicyBlock.p(
      'We resolve grievances within one month of receiving them. On request, we will provide this policy in English or in any language listed in the Eighth Schedule to the Constitution of India.'),
  PolicyBlock.h2('Accountability and onward transfer'),
  PolicyBlock.h3('Information sharing'),
  PolicyBlock.p(
      'Except as described below, we do not share your Personal Data with third parties unless you have consented. We use service providers for the following:'),
  PolicyBlock.bullet('Hosting and database: Render.'),
  PolicyBlock.bullet(
      'Payments: Google Play Billing on Android and Apple’s App Store on iPhone, to sell and renew plans. Google and Apple process your payment details under their own terms; we receive only the purchase status described under Plans and payments.'),
  PolicyBlock.bullet(
      'App distribution: the Google Play Store and the Apple App Store, under their own policies. We do not send them your Vault Data.'),
  PolicyBlock.bullet(
      'App notifications: the push services of Google and Apple.'),
  PolicyBlock.p(
      'To protect the confidentiality and security of your Personal Data, we have data processing terms in place with service providers that handle it. They may use it only to provide services to us. We remain responsible for Personal Data processed on our behalf.'),
  PolicyBlock.p(
      'We disclose Sensitive Personal Data or Information to a third party only with your prior consent, except where a Government agency is lawfully entitled to it. We cannot disclose the contents of your Vault Data, because we cannot read it.'),
  PolicyBlock.p(
      'We may provide Personal Data to a third party in connection with a merger, acquisition or transfer of the Service. That party must either keep honouring this policy or, if it proposes a material change affecting data collected earlier, tell you and ask for your consent first.'),
  PolicyBlock.h3('International transfer and storage'),
  PolicyBlock.p(
      'Our app and database are hosted on Render, and our database is located in Singapore. This means your Personal Data, including encrypted Vault Data, Vault Details and Administrative Data, is stored outside India. Render and our other providers may also access or process it from other countries where they operate. We make this transfer to provide the Service you have asked for, and we use providers that are required to protect your data.'),
  PolicyBlock.h2('Retention and deletion'),
  PolicyBlock.p(
      'We keep Personal Data only for as long as we need it for the purposes in this policy, or as long as the law requires.'),
  PolicyBlock.table([
    ['Data', 'How long we keep it'],
    [
      'Vault Data, Vault Details, profile and preferences',
      'Until you delete them or delete your account'
    ],
    [
      'Backups',
      'Our hosting provider keeps continuous backups of our database. Data you delete stays in them until they age out, up to seven days after deletion.'
    ],
    [
      'App notification token',
      'Until you turn off notifications or delete your account'
    ],
    [
      'Security logs',
      'One year from the date of each log entry, then deleted. Extendable in case of legal compliance requirements.'
    ],
    ['Consent and withdrawal records', 'one year after your account is closed'],
    [
      'Email address after account deletion',
      'Only as needed for the consent record and your opt-out entry'
    ],
    [
      'Plan and purchase records',
      'Until you delete your account. The security log keeps a note of plan changes and purchases, without payment details, for one year after your account is deleted, like other security logs. Google and Apple keep their own payment records under their policies.'
    ],
    ['Marketing opt-out', 'A hashed entry, so we keep honouring your opt-out']
  ]),
  PolicyBlock.h3('Backups'),
  PolicyBlock.p(
      'Our hosting provider, Render, backs up our database automatically so that we can recover the Service after a failure. The backups are continuous, so the database can be restored to any moment within the provider’s recovery window, i.e. up to seven days. A database export created in the provider’s dashboard is also kept for up to seven days. When you delete data, it is removed from the live Service straight away, but it stays in these backups until they age out. We use backups only to recover the Service. If we restore one, we delete again anything you had already deleted.'),
  PolicyBlock.h3('Deletion of Vault Records and Accounts'),
  PolicyBlock.p(
      'You may delete individual vault records or request deletion of your Tijori.ai account using the deletion controls made available through the Service. When you delete an individual record, it is removed from active storage in accordance with the Service’s deletion process. Account deletion initiates the deletion of the associated encrypted vault data and other information eligible for deletion, subject to any retention required or permitted by applicable law.'),
  PolicyBlock.p(
      'Deletion of encrypted vault data does not necessarily mean that every item of information associated with your account is deleted at the same moment. Certain account, consent, or security-logs may be retained for the periods described in this Policy where necessary for security, dispute resolution, legal compliance or accounting purposes. We will not retain personal data for longer than is necessary for the applicable purpose, subject to applicable legal requirements.'),
  PolicyBlock.p(
      'Deletion does not remove copies held outside the Service by you or by people you shared records with.',
      lead: 'Copies outside the Service.'),
  PolicyBlock.h2('Security'),
  PolicyBlock.p(
      'The security of your Personal Data is important to us. Your Vault Data is never sent to our servers without first being encrypted on your device. The key is generated on your device and stays under your control. We do not hold your key and have no master key or administrator override. No internet or electronic transmission and no system is ever fully secure. Risks remain, including lost or infected devices, stolen credentials and software faults. Vault Details are not encrypted, as explained above.'),
  PolicyBlock.p(
      'your encrypted documents are permanently lost unless you hold another copy. Resetting your password does not restore them, and we cannot recover them.Please keep your device, password and key secure, never share your key, and check sharing permissions before you grant access. If you have questions about security, contact us.',
      lead: 'If you lose your key,'),
  PolicyBlock.h2('Recourse and enforcement'),
  PolicyBlock.p(
      'You may contact us about our practices or to make a complaint. Our Grievance Officer is:'),
  PolicyBlock.p(
      'Data Protection Officer and Grievance Officer Strategy Shastra Innovations Private Limited (Tijori.ai) Email: founder@tijori.ai',
      lead: 'Prashant Dhonde'),
  PolicyBlock.p(
      'We resolve grievances within one month of receiving them. Please do not send your password, key or unnecessary copies of documents.'),
  PolicyBlock.h3('Additional terms'),
  PolicyBlock.h3('Minimum age'),
  PolicyBlock.p(
      'The Service is not directed to, and is not intended to be used by, anyone under the age of 18. We do not offer child accounts and do not knowingly collect Personal Data from anyone under 18. If you become aware that someone under 18 has given us Personal Data, please contact us. If we become aware that someone under 18 has given us Personal Data, we will take steps to delete it. You may store records about your own children in your own vault, such as a birth certificate, if you are entitled to. That is Vault Data, which we cannot access.'),
  PolicyBlock.h3('Updates to this Privacy Policy'),
  PolicyBlock.p(
      'We may update this policy from time to time and will make the current version available in the app and on our website, with the “Last revised” date. If we make a material change, we will tell you in the app or by email before it takes effect. Where the law requires fresh consent, we will ask for it first. A new feature that uses your Personal Data in a new way will have its own notice and consent before it launches.'),
  PolicyBlock.h3('Contact us'),
  PolicyBlock.p('Email: founder@Tijori.ai'),
];
