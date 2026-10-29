/// A signup waiting for its email and mobile codes. No account exists on
/// the server until both are verified and the signup is completed.
class SignupSession {
  const SignupSession({
    required this.id,
    required this.email,
    required this.mobile,
    required this.emailVerified,
    required this.mobileVerified,
  });

  final String id;
  final String email;

  /// Null when signup has no mobile step (SMS is switched off on the server).
  final String? mobile;
  final bool emailVerified;
  final bool mobileVerified;

  bool get hasMobileStep => mobile != null;

  bool get complete => emailVerified && (!hasMobileStep || mobileVerified);

  SignupSession copyWith({bool? emailVerified, bool? mobileVerified}) =>
      SignupSession(
        id: id,
        email: email,
        mobile: mobile,
        emailVerified: emailVerified ?? this.emailVerified,
        mobileVerified: mobileVerified ?? this.mobileVerified,
      );
}
