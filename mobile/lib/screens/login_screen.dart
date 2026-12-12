import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/features.dart';
import '../core/platform.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';
import '../widgets/signup_consent.dart';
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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final busy = state.loading || _starting;
    final verifying = _register && kVerifySignup;
    final error = verifying ? _signupError : state.error;

    // Wide windows (the website): the brand on the left, the form on the
    // right. Phones: stacked.
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final form = Surface(
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.passwordChangedElsewhere && !_register) ...[
              const _Note(
                'Your password was changed, so you were signed out '
                'here. Sign in with the new password.',
              ),
              const SizedBox(height: 16),
            ],
            if (state.signedOutIdle && !_register) ...[
              const _Note(
                'You were signed out because Tijori was closed or in '
                'the background for 15 minutes. Please sign in again.',
              ),
              const SizedBox(height: 16),
            ] else if (state.sessionExpired && !_register) ...[
              const _Note(
                'Your sign-in has ended. Please sign in again.',
              ),
              const SizedBox(height: 16),
            ],
            if (state.webSessionEnded) ...[
              const _Note(
                'Your web sign-in ended after 12 hours. Please sign '
                'in again.',
              ),
              const SizedBox(height: 16),
            ],
            if (state.deviceWasRemoved) ...[
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF4E5),
                  borderRadius: BorderRadius.circular(16),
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
              const SizedBox(height: 16),
            ],
            if (_register) ...[
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration:
                    const InputDecoration(labelText: 'Your name'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Enter your name' : null,
              ),
              const SizedBox(height: 14),
            ],
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Email'),
              validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                      .hasMatch((v ?? '').trim())
                  ? null
                  : 'Enter a valid email',
            ),
            if (verifying && state.smsEnabled) ...[
              const SizedBox(height: 14),
              TextFormField(
                controller: _mobile,
                keyboardType: TextInputType.phone,
                autofillHints: const [
                  AutofillHints.telephoneNumberNational
                ],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: const InputDecoration(
                  labelText: 'Mobile number',
                  prefixText: '+91 ',
                  helperText: 'We will send a code by SMS',
                ),
                validator: (v) =>
                    RegExp(r'^[6-9]\d{9}$').hasMatch(v ?? '')
                        ? null
                        : 'Enter a 10-digit Indian mobile number',
              ),
            ],
            const SizedBox(height: 14),
            TextFormField(
              controller: _password,
              obscureText: !_showPassword,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: [
                _register
                    ? AutofillHints.newPassword
                    : AutofillHints.password,
              ],
              decoration: InputDecoration(
                labelText: 'Password',
                helperText: _register ? 'At least 8 characters' : null,
                suffixIcon: IconButton(
                  tooltip:
                      _showPassword ? 'Hide password' : 'Show password',
                  icon: Icon(_showPassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined),
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                ),
              ),
              validator: (v) => _register && (v ?? '').length < 8
                  ? 'Use at least 8 characters'
                  : (v ?? '').isEmpty
                      ? 'Enter your password'
                      : null,
            ),
            if (!_register)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: busy
                      ? null
                      : () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ForgotPasswordScreen(
                                  email: _email.text.trim()),
                            ),
                          ),
                  child: const Text('Forgot password?'),
                ),
              ),
            const SizedBox(height: 20),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(error,
                    style: const TextStyle(color: Colors.red)),
              ),
            FilledButton(
              onPressed: busy ? null : _submit,
              child: busy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : Text(!_register
                      ? 'Sign in'
                      : verifying
                          ? 'Send verification codes'
                          : 'Create account'),
            ),
            if (AppPlatform.isWeb)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'New to Tijori? Create your account in the Tijori '
                  'app, then sign in here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: TijoriTheme.muted),
                ),
              )
            else
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                          _register = !_register;
                          _signupError = null;
                        }),
                child: Text(_register
                    ? 'I already have an account'
                    : 'Create a new account'),
              ),
          ],
        ),
      ),
    );

    return LavenderPage(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 980 : 440),
                child: wide
                    ? Row(
                        children: [
                          const Expanded(child: _Brand(wide: true)),
                          const SizedBox(width: 56),
                          SizedBox(width: 440, child: form),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const _Brand(wide: false),
                          const SizedBox(height: 22),
                          form,
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The logo, the promise and the "private and locked" picture.
class _Brand extends StatelessWidget {
  const _Brand({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final align =
        wide ? CrossAxisAlignment.start : CrossAxisAlignment.center;
    final textAlign = wide ? TextAlign.start : TextAlign.center;
    return Column(
      crossAxisAlignment: align,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset('assets/images/art_logo.png',
                width: wide ? 52 : 44,
                height: wide ? 52 : 44,
                excludeFromSemantics: true),
            const SizedBox(width: 8),
            // Text.rich, not RichText: it inherits the app's font.
            Text.rich(
              const TextSpan(
                children: [
                  TextSpan(text: 'tijori'),
                  TextSpan(
                      text: '.ai',
                      style: TextStyle(color: TijoriTheme.accent)),
                ],
              ),
              style: TextStyle(
                  fontSize: wide ? 38 : 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.2,
                  color: TijoriTheme.brand),
            ),
          ],
        ),
        SizedBox(height: wide ? 14 : 8),
        Text(
          'Your family, better prepared.\nEncrypted on your device.',
          textAlign: textAlign,
          style: TextStyle(
              color: TijoriTheme.muted,
              height: 1.5,
              fontSize: wide ? 17 : 14),
        ),
        SizedBox(height: wide ? 26 : 14),
        Image.asset('assets/images/art_privacy.png',
            width: wide ? 300 : 150,
            height: wide ? 300 : 150,
            excludeFromSemantics: true),
      ],
    );
  }
}

/// A soft note above the form: why they were signed out, and similar.
class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: TijoriTheme.softAccent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(text,
          style: const TextStyle(color: TijoriTheme.accentInk, height: 1.35)),
    );
  }
}
