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
  final String mobile;
  final bool emailVerified;
  final bool mobileVerified;

  bool get complete => emailVerified && mobileVerified;

  SignupSession copyWith({bool? emailVerified, bool? mobileVerified}) =>
      SignupSession(
        id: id,
        email: email,
        mobile: mobile,
        emailVerified: emailVerified ?? this.emailVerified,
        mobileVerified: mobileVerified ?? this.mobileVerified,
      );
}
