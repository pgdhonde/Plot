/// Version of the notices the signup consent refers to. Change it whenever
/// the Privacy Notice or the Terms change, so each record says which text
/// was agreed to.
const consentNoticeVersion = 'privacy-1.0';

/// The choices made on "Your Privacy Matters" before signup.
class SignupConsent {
  const SignupConsent({
    required this.privacyNotice,
    required this.terms,
    required this.adult,
    required this.marketing,
  });

  final bool privacyNotice;

  /// null when the Terms box isn't shown (no Terms document yet).
  final bool? terms;
  final bool adult;
  final bool marketing;

  /// What is recorded on the server: purpose → "grant" or "decline".
  Map<String, String> get records => {
        'privacy_notice': privacyNotice ? 'grant' : 'decline',
        if (terms != null) 'terms': terms! ? 'grant' : 'decline',
        'age_18_plus': adult ? 'grant' : 'decline',
        'marketing': marketing ? 'grant' : 'decline',
      };
}
