import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/features.dart';
import '../core/platform.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/sign_in_look.dart';
import '../widgets/signup_consent.dart';
import '../widgets/web_sign_in_layout.dart';
import 'forgot_password_screen.dart';
import 'verify_signup_screen.dart';

/// Signup verifies the email and the mobile number with one-time codes
/// (email via SMTP, SMS via 2Factor). While the server has SMS switched off,
/// signup asks for the email only. Without provider keys in
/// backend/.env, a development backend prints the codes in its console.
///
/// For local testing only, `--dart-define=TIJORI_VERIFY_SIGNUP=false` skips
/// verification via the /auth/register shortcut, which production servers
/// refuse.
const bool kVerifySignup =
    bool.fromEnvironment('TIJORI_VERIFY_SIGNUP', defaultValue: true);

/// A new password: at least 8 characters, with a letter and a number.
/// Checked when an account is created; existing passwords still work.
String? newPasswordProblem(String v) =>
    v.length < 8 || !RegExp(r'[A-Za-z]').hasMatch(v) || !RegExp(r'\d').hasMatch(v)
        ? 'Use at least 8 characters, with letters and numbers'
        : null;

// The sign-in screens' own blues (from the design).

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _mobile = TextEditingController();
  final _password = TextEditingController();
  // On the web, accounts are created in the app (ADR-008).
  bool _register = !AppPlatform.isWeb;
  bool _starting = false;
  // The eye button: show what was typed, to check it.
  bool _showPassword = false;
  String? _signupError;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().loadAuthOptions();
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _mobile.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final state = context.read<AppState>();
    if (!_register) {
      await state.login(email: _email.text.trim(), password: _password.text);
      return;
    }
    // "Your Privacy Matters" first: no code is sent and nothing is kept
    // unless they agree.
    if (signupConsentEnabled) {
      final consent = await showSignupConsent(context);
      if (consent == null || !mounted) return;
      await state.rememberSignupConsent(_email.text.trim(), consent);
      if (!mounted) return;
    }
    if (!kVerifySignup) {
      await state.registerAndSetup(
        displayName: _name.text.trim(),
        email: _email.text.trim(),
        password: _password.text,
      );
      return;
    }

    setState(() {
      _starting = true;
      _signupError = null;
    });
    try {
      final session = await state.startSignup(
        displayName: _name.text.trim(),
        email: _email.text.trim(),
        mobile: state.smsEnabled ? '+91${_mobile.text.trim()}' : null,
        password: _password.text,
      );
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => VerifySignupScreen(session: session),
      ));
    } on ApiException catch (e) {
      setState(() => _signupError = switch (e.statusCode) {
            409 => e.message.contains('mobile')
                ? 'This mobile number already has an account. Sign in instead.'
                : 'This email already has an account. Sign in instead.',
            429 => 'Too many attempts. Please wait a while and try again.',
            502 => state.smsEnabled
                ? "We couldn't send your codes right now. Please try again."
                : "We couldn't send your code right now. Please try again.",
            _ => e.message,
          });
    } catch (_) {
      setState(() =>
          _signupError = 'Could not reach Tijori. Check your connection.');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _switchMode() => setState(() {
        _register = !_register;
        _signupError = null;
      });

  void _forgot() => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ForgotPasswordScreen(email: _email.text.trim()),
      ));

  // ------------------------------------------------------------ shared parts

  String? _nameProblem(String? v) =>
      (v ?? '').trim().isEmpty ? 'Enter your name' : null;

  String? _emailProblem(String? v) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim())
          ? null
          : 'Enter a valid email';

  String? _mobileProblem(String? v) => RegExp(r'^[6-9]\d{9}$').hasMatch(v ?? '')
      ? null
      : 'Enter a 10-digit Indian mobile number';

  String? _passwordProblem(String? v) => _register
      ? newPasswordProblem(v ?? '')
      : (v ?? '').isEmpty
          ? 'Enter your password'
          : null;

  Widget _eye() => IconButton(
        tooltip: _showPassword ? 'Hide password' : 'Show password',
        icon: Icon(_showPassword
            ? Icons.visibility_off_outlined
            : Icons.visibility_outlined),
        onPressed: () => setState(() => _showPassword = !_showPassword),
      );

  /// Why the person was signed out, and similar notes.
  List<Widget> _notices(AppState state) => [
        if (state.passwordChangedElsewhere && !_register)
          const SignInNote('Your password was changed, so you were signed out '
              'here. Sign in with the new password.'),
        if (state.signedOutIdle && !_register)
          const SignInNote('You were signed out because Tijori was closed or in '
              'the background for 15 minutes. Please sign in again.')
        else if (state.sessionExpired && !_register)
          const SignInNote('Your sign-in has ended. Please sign in again.'),
        if (state.webSessionEnded)
          const SignInNote('Your web sign-in ended after 12 hours. Please sign '
              'in again.'),
        if (state.deviceWasRemoved)
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4E5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(
                  child: Text(
                    'This device was removed from your Tijori '
                    'account. Its keys have been deleted from it.',
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: state.dismissDeviceRemoved,
                ),
              ],
            ),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final busy = state.loading || _starting;
    final verifying = _register && kVerifySignup;
    final error = verifying ? _signupError : state.error;
    if (AppPlatform.isWeb) {
      return Scaffold(
        body: SafeArea(
          child: WebSignInLayout(
              form: _webForm(state, busy: busy, error: error)),
        ),
      );
    }
    return _phone(state, busy: busy, verifying: verifying, error: error);
  }

  // ------------------------------------------------------------ the phone

  /// The logo pinned top left; the title, the Login / Create Account tabs
  /// and the form centred below it.
  Widget _phone(AppState state,
      {required bool busy, required bool verifying, required String? error}) {
    final register = _register;
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FE),
      body: Stack(
        children: [
          const Positioned.fill(child: CustomPaint(painter: SignInBackdrop())),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 14, 20, 0),
                  child: SignInTopBrand(),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 480),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              register
                                  ? const SignInTitle(
                                      title: 'Create your ',
                                      highlight: 'Tijori',
                                      line: 'Start organising what matters '
                                          'to your family.')
                                  : const SignInTitle(
                                      title: 'Welcome back',
                                      line: "Sign in to access your family's "
                                          'Tijori.'),
                              const SizedBox(height: 22),
                              _card(state,
                                  busy: busy, verifying: verifying, error: error),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(AppState state,
      {required bool busy, required bool verifying, required String? error}) {
    final register = _register;
    return SignInCard(
      children: [
        SignInTabs(
          register: register,
          onChanged: busy ? null : (_) => _switchMode(),
        ),
        const SizedBox(height: 20),
        ..._notices(state),
        if (register) ...[
          SignInField(
            controller: _name,
            label: 'Your name',
            hint: 'Your full name',
            icon: Icons.person_outline,
            capitalization: TextCapitalization.words,
            autofill: const [AutofillHints.name],
            validator: _nameProblem,
          ),
          const SizedBox(height: 16),
        ],
        SignInField(
          controller: _email,
          label: 'Email address',
          hint: 'you@example.com',
          icon: Icons.mail_outline,
          keyboard: TextInputType.emailAddress,
          autofill: const [AutofillHints.email],
          validator: _emailProblem,
        ),
        if (verifying && state.smsEnabled) ...[
          const SizedBox(height: 16),
          SignInField(
            controller: _mobile,
            label: 'Mobile number',
            hint: '10-digit mobile number',
            icon: Icons.phone_iphone,
            prefix: '+91 ',
            keyboard: TextInputType.phone,
            autofill: const [AutofillHints.telephoneNumberNational],
            formatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(10),
            ],
            helper: 'We will send a code by SMS',
            validator: _mobileProblem,
          ),
        ],
        const SizedBox(height: 16),
        SignInField(
          controller: _password,
          label: register ? 'Create password' : 'Password',
          hint: register ? 'Create a strong password' : 'Enter your password',
          icon: Icons.lock_outline,
          obscure: !_showPassword,
          autofill: [
            register ? AutofillHints.newPassword : AutofillHints.password,
          ],
          suffix: _eye(),
          validator: _passwordProblem,
        ),
        if (register) ...[
          const SizedBox(height: 12),
          const SignInTip('Use at least 8 characters, with letters and numbers.'),
          const SizedBox(height: 20),
        ] else ...[
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: busy ? null : _forgot,
              child: const Text('Forgot password?',
                  style: TextStyle(
                      color: signInBlue,
                      fontWeight: FontWeight.w700,
                      fontSize: 15)),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(error,
                style: const TextStyle(color: Color(0xFFC62828))),
          ),
        SignInButton(
          key: const ValueKey('sign-in-submit'),
          label: register ? 'Create my Tijori' : 'Login securely',
          arrow: true,
          busy: busy,
          onPressed: busy ? null : _submit,
        ),
      ],
    );
  }

  // ------------------------------------------------------------ the web

  /// The web form, unchanged (ADR-008): sign in only.
  Widget _webForm(AppState state,
      {required bool busy, required String? error}) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ..._notices(state),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'Email'),
            validator: _emailProblem,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _password,
            obscureText: !_showPassword,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.password],
            decoration:
                InputDecoration(labelText: 'Password', suffixIcon: _eye()),
            validator: _passwordProblem,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: busy ? null : _forgot,
              child: const Text('Forgot password?'),
            ),
          ),
          const SizedBox(height: 20),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(error, style: const TextStyle(color: Colors.red)),
            ),
          FilledButton(
            onPressed: busy ? null : _submit,
            child: busy
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Sign in'),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock_outline, size: 15, color: TijoriTheme.muted),
                SizedBox(width: 6),
                Flexible(
                  child: Text(
                    "On a shared computer? Sign out when you're done.",
                    style: TextStyle(color: TijoriTheme.muted, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
