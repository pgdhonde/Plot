import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/signup_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// Forgot password: the email gets a 6-digit code (and the mobile one too
/// while SMS is on); with it, a new password. Then this device is signed in.
///
/// The password never unlocks encrypted data, so nothing is lost: the keys on
/// this device stay, and a new device still needs linking or a backup code.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.email = ''});

  final String email;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _sms = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  PasswordResetStart? _started;
  bool _busy = false;
  bool _show = false;
  String? _error;
  int _wait = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in [_email, _code, _sms, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  void _countDown(int seconds) {
    _timer?.cancel();
    setState(() => _wait = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _wait = _wait > 0 ? _wait - 1 : 0);
      if (_wait == 0) t.cancel();
    });
  }

  String _message(ApiException e) => switch (e.statusCode) {
        400 => "That code doesn't match. Check it and try again.",
        410 => 'This code has expired. Send a new one.',
        429 => 'Too many attempts. Please wait a while and try again.',
        502 => "We couldn't send your code right now. Please try again.",
        _ => e.message,
      };

  Future<void> _send() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final started =
          await context.read<AppState>().startPasswordReset(email);
      if (!mounted) return;
      setState(() {
        _started = started;
        _code.clear();
        _sms.clear();
      });
      _countDown(started.resendAfterSeconds);
    } on ApiException catch (e) {
      setState(() => _error = _message(e));
    } catch (_) {
      setState(() => _error = 'Could not reach Tijori. Check your connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    if (!_formKey.currentState!.validate()) return;
    final state = context.read<AppState>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.completePasswordReset(
        email: _email.text,
        started: _started!,
        emailCode: _code.text,
        mobileCode: _started!.needsSms ? _sms.text : null,
        newPassword: _password.text,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).popUntil((route) => route.isFirst);
      messenger.showSnackBar(const SnackBar(
          content: Text('Your password has been changed.')));
    } on ApiException catch (e) {
      setState(() => _error = _message(e));
    } catch (_) {
      setState(() => _error = 'Could not reach Tijori. Check your connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _codeField(TextEditingController c, String label, {String? helper}) =>
      TextFormField(
        controller: c,
        keyboardType: TextInputType.number,
        maxLength: 6,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          counterText: '',
        ),
        validator: (v) => RegExp(r'^\d{6}$').hasMatch(v ?? '')
            ? null
            : 'Enter the 6-digit code',
      );

  List<Widget> _askEmail() => [
        const Text(
          "Enter your account's email. We'll send you a 6-digit code to set "
          'a new password.',
          style: TextStyle(color: TijoriTheme.muted, height: 1.4),
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(labelText: 'Email'),
          onFieldSubmitted: (_) => _busy ? null : _send(),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy ? null : _send,
          child: Text(_busy ? 'Sending…' : 'Send code'),
        ),
      ];

  List<Widget> _enterCode(PasswordResetStart started) => [
        Text(
          'If an account exists for ${_email.text.trim()}, we have sent a '
          '6-digit code. It expires in 10 minutes. Not there? Check your spam '
          'folder.',
          style: const TextStyle(color: TijoriTheme.muted, height: 1.4),
        ),
        const SizedBox(height: 16),
        _codeField(_code, 'Code from your email'),
        if (started.needsSms) ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: _sms,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Code from your SMS',
              helperText: 'If your account has a mobile number',
              counterText: '',
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextFormField(
          controller: _password,
          obscureText: !_show,
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(
            labelText: 'New password',
            helperText: 'At least 8 characters',
            suffixIcon: IconButton(
              tooltip: _show ? 'Hide password' : 'Show password',
              icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
          validator: (v) =>
              (v ?? '').length < 8 ? 'Use at least 8 characters' : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _confirm,
          obscureText: !_show,
          decoration: const InputDecoration(labelText: 'Confirm new password'),
          validator: (v) =>
              v != _password.text ? "The passwords don't match" : null,
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy ? null : _reset,
          child: Text(_busy ? 'Resetting…' : 'Reset password'),
        ),
        TextButton(
          onPressed: _busy || _wait > 0 ? null : _send,
          child: Text(_wait > 0 ? 'Resend code in ${_wait}s' : 'Resend code'),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final started = _started;
    return Scaffold(
      appBar: AppBar(title: const Text('Reset your password')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...started == null ? _askEmail() : _enterCode(started),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.red)),
                    ],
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
