import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../models/consent_models.dart';
import '../models/plan_models.dart';
import '../screens/privacy_policy_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// "Your Privacy Matters": shown before a new account's email code is sent.
/// Returns the choices, or null if the person cancels (nothing is sent).
///
/// The free-trial notice is included when this build has pricing, or when
/// the server says plans are switched on (it then requires the notice).
Future<SignupConsent?> showSignupConsent(BuildContext context) async {
  var trial = pricingEnabled;
  if (!trial) {
    final state = context.read<AppState>();
    trial = await state
        .loadPlansLive()
        .timeout(const Duration(seconds: 8), onTimeout: () => state.plansLive);
    if (!context.mounted) return null;
  }
  return showModalBottomSheet<SignupConsent>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: TijoriTheme.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => SignupConsentSheet(trialNotice: trial),
  );
}

class SignupConsentSheet extends StatefulWidget {
  const SignupConsentSheet({super.key, this.trialNotice = pricingEnabled});

  /// Show the free-trial notice (ADR-018 decision 9), which must be ticked.
  final bool trialNotice;

  @override
  State<SignupConsentSheet> createState() => _SignupConsentSheetState();
}

class _SignupConsentSheetState extends State<SignupConsentSheet> {
  // Nothing is ticked for them.
  bool _privacy = false;
  bool _terms = false;
  bool _adult = false;
  bool _marketing = false;
  bool _trial = false;

  bool get _ready =>
      _privacy &&
      _adult &&
      (!termsConsentEnabled || _terms) &&
      (!widget.trialNotice || _trial);

  void _agree() => Navigator.pop(
        context,
        SignupConsent(
          privacyNotice: _privacy,
          terms: termsConsentEnabled ? _terms : null,
          adult: _adult,
          marketing: _marketing,
          trial: widget.trialNotice ? _trial : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.92,
      // One piece rather than a lazy list, so the scroll length is exact.
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'REQUIRED BEFORE SIGN-UP',
                        style: TextStyle(
                          fontSize: 12,
                          letterSpacing: 1.4,
                          fontWeight: FontWeight.w800,
                          color: TijoriTheme.accent,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Your Privacy Matters',
                        style: TextStyle(
                          fontSize: 26,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          color: TijoriTheme.ink,
                        ),
                      ),
                    ],
                  ),
                ),
                Image.asset('assets/images/art_privacy.png',
                    width: 64, height: 64, excludeFromSemantics: true),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Before we send your sign-up code, please review and confirm the '
              'following.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 14.5),
            ),
            const SizedBox(height: 18),
            const Text('How Tijori.ai processes your information',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: TijoriTheme.glass,
                border: Border.all(color: TijoriTheme.glassEdge),
                borderRadius: BorderRadius.circular(20),
                boxShadow: TijoriTheme.cardShadow,
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What you should know',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                  SizedBox(height: 6),
                  Text(
                    'Tijori.ai processes personal data to create and secure '
                    'your account, authenticate you, provide your digital vault '
                    'and its features, maintain security, offer support, and '
                    'deliver services you request.',
                    style: _body,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Stored information may include financial, property, '
                    'insurance, family, personal, employment, business and '
                    'other information.',
                    style: _body,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Our Privacy Notice explains the information we collect, '
                    'why we use it, safeguards, retention, sharing and your '
                    'privacy rights.',
                    style: _body,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const Text('Please confirm',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 10),
            _ConsentBox(
              value: _privacy,
              onChanged: (v) => setState(() => _privacy = v),
              text: 'I have read the Privacy Notice and consent to the '
                  'processing of my personal data for purposes that require '
                  'my consent.',
              required: true,
              art: 'assets/images/art_privacy.png',
              linkLabel: 'Read Privacy Notice',
              onLink: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const PrivacyPolicyScreen(),
              )),
            ),
            if (termsConsentEnabled)
              _ConsentBox(
                value: _terms,
                onChanged: (v) => setState(() => _terms = v),
                text: 'I have read and agree to the Terms & Conditions.',
                required: true,
              ),
            _ConsentBox(
              value: _adult,
              onChanged: (v) => setState(() => _adult = v),
              text: 'I confirm that I am 18 years of age or older.',
              required: true,
              art: 'assets/images/art_age.png',
            ),
            if (widget.trialNotice) ...[
              const SizedBox(height: 10),
              TrialNoticeCard(
                endsOn: trialEndFrom(DateTime.now()),
                value: _trial,
                onChanged: (v) => setState(() => _trial = v),
              ),
            ],
            const SizedBox(height: 10),
            const Text('Optional communication',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 10),
            _ConsentBox(
              value: _marketing,
              onChanged: (v) => setState(() => _marketing = v),
              text: 'I would like to receive product updates, news and offers '
                  'from Tijori.ai.',
              required: false,
              art: 'assets/images/art_comms.png',
              note: 'You can change your marketing preferences later. This is '
                  'optional and does not affect account access.',
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: const Text('Cancel',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _ready ? _agree : null,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: const Text('Agree & send code',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Age confirmation is a self-declaration, not independent age '
              'verification.',
              textAlign: TextAlign.center,
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

const _body = TextStyle(color: Color(0xFF55607A), fontSize: 13.5, height: 1.5);

class _ConsentBox extends StatelessWidget {
  const _ConsentBox({
    required this.value,
    required this.onChanged,
    required this.text,
    required this.required,
    this.linkLabel,
    this.onLink,
    this.note,
    this.art,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String text;
  final bool required;
  final String? linkLabel;
  final VoidCallback? onLink;
  final String? note;

  /// A small illustration on the right, if there is one for this box.
  final String? art;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          // A violet edge once ticked.
          side: BorderSide(
              color: value ? const Color(0xFFB9A8F5) : TijoriTheme.line,
              width: value ? 1.4 : 1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 14, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: value,
                  onChanged: (v) => onChanged(v ?? false),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            style: const TextStyle(
                                fontSize: 14,
                                height: 1.45,
                                color: TijoriTheme.ink),
                            children: [
                              TextSpan(text: '$text  '),
                              TextSpan(
                                text: required ? 'REQUIRED' : 'OPTIONAL',
                                style: TextStyle(
                                  fontSize: 11,
                                  letterSpacing: 1.1,
                                  fontWeight: FontWeight.w800,
                                  color: required
                                      ? const Color(0xFFB3261E)
                                      : TijoriTheme.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (note != null) ...[
                          const SizedBox(height: 6),
                          Text(note!,
                              style: const TextStyle(
                                  color: TijoriTheme.muted, fontSize: 12.5)),
                        ],
                        if (linkLabel != null)
                          InkWell(
                            onTap: onLink,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Wraps rather than overflowing beside
                                  // the picture on a narrow phone.
                                  Flexible(
                                    child: Text(
                                      linkLabel!,
                                      style: const TextStyle(
                                        color: TijoriTheme.accentInk,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  const Icon(Icons.north_east,
                                      size: 14, color: TijoriTheme.accentInk),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (art != null) ...[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Image.asset(art!,
                        width: 52, height: 52, excludeFromSemantics: true),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The trial notice (ADR-018), word for word as approved: the server knows
/// its fingerprint (trialNoticeCanonical).
class TrialNoticeCard extends StatelessWidget {
  const TrialNoticeCard({
    super.key,
    required this.endsOn,
    required this.value,
    required this.onChanged,
  });

  final DateTime endsOn;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    const amber = Color(0xFF8A5A00);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xFFFFF8E6),
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xFFF1D58A)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.card_giftcard_outlined, color: amber, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(trialNoticeTitle,
                        style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: TijoriTheme.ink)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(
                  style: _body,
                  children: [
                    const TextSpan(text: trialNoticeBodyBeforeDate),
                    TextSpan(
                      text: _date(endsOn),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const TextSpan(text: trialNoticeBodyAfterDate),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(
                  style: _body,
                  children: [
                    TextSpan(text: trialNoticeWarning.substring(0, _cut)),
                    const TextSpan(
                      text: _strong,
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFB3261E)),
                    ),
                    TextSpan(
                        text: trialNoticeWarning
                            .substring(_cut + _strong.length)),
                  ],
                ),
              ),
              CheckboxListTile(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text.rich(TextSpan(children: [
                  TextSpan(
                      text: '$trialNoticeCheckbox  ',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(
                    text: 'REQUIRED',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.1,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFB3261E),
                    ),
                  ),
                ])),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _strong = 'permanently deleted';
  static final _cut = trialNoticeWarning.indexOf(_strong);

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String _date(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';
}
