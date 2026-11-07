import 'package:flutter/material.dart';

import '../core/features.dart';
import '../models/consent_models.dart';
import '../screens/privacy_policy_screen.dart';
import '../theme.dart';

/// "Your Privacy Matters": shown before a new account's email code is sent.
/// Returns the choices, or null if the person cancels (nothing is sent).
Future<SignupConsent?> showSignupConsent(BuildContext context) =>
    showModalBottomSheet<SignupConsent>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => const SignupConsentSheet(),
    );

class SignupConsentSheet extends StatefulWidget {
  const SignupConsentSheet({super.key});

  @override
  State<SignupConsentSheet> createState() => _SignupConsentSheetState();
}

class _SignupConsentSheetState extends State<SignupConsentSheet> {
  // Nothing is ticked for them.
  bool _privacy = false;
  bool _terms = false;
  bool _adult = false;
  bool _marketing = false;

  bool get _ready => _privacy && _adult && (!termsConsentEnabled || _terms);

  void _agree() => Navigator.pop(
        context,
        SignupConsent(
          privacyNotice: _privacy,
          terms: termsConsentEnabled ? _terms : null,
          adult: _adult,
          marketing: _marketing,
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.92,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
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
                        color: Color(0xFF2B5BE0),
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
              color: const Color(0xFFF4F7FC),
              border: Border.all(color: const Color(0xFFE2E8F2)),
              borderRadius: BorderRadius.circular(14),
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
          ),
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
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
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
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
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
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String text;
  final bool required;
  final String? linkLabel;
  final VoidCallback? onLink;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xFFE2E8F2)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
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
                                  Text(
                                    linkLabel!,
                                    style: const TextStyle(
                                      color: Color(0xFF2B5BE0),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  const Icon(Icons.north_east,
                                      size: 14, color: Color(0xFF2B5BE0)),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
