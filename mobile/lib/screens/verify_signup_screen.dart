import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/signup_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';

/// Second signup step: enter the codes sent by email and by SMS. The account
/// is created only once both are verified.
class VerifySignupScreen extends StatefulWidget {
  const VerifySignupScreen({super.key, required this.session});

  final SignupSession session;

  @override
  State<VerifySignupScreen> createState() => _VerifySignupScreenState();
}

class _VerifySignupScreenState extends State<VerifySignupScreen> {
  late SignupSession _session = widget.session;
  bool _completing = false;
  String? _completeError;

  Future<void> _verify(String channel, String code) async {
    final state = context.read<AppState>();
    final updated = await state.verifySignupCode(_session, channel, code);
    if (!mounted) return;
    setState(() => _session = updated);
    if (updated.complete) await _complete();
  }

  Future<void> _complete() async {
    setState(() {
      _completing = true;
      _completeError = null;
    });
    final state = context.read<AppState>();
    await state.completeSignup(_session);
    if (!mounted) return;
    if (state.authenticated) {
      // The root now shows the home screen; drop this signup route.
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else {
      setState(() {
        _completing = false;
        _completeError = state.error ?? 'Could not create your account';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return LavenderPage(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('Verify your details')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _session.hasMobileStep
                        ? 'We sent a 6-digit code to your email and another '
                            'to your mobile. Codes expire in 5 minutes.'
                        : 'We sent a 6-digit code to your email. It expires '
                            'in 5 minutes.',
                    style:
                        const TextStyle(color: TijoriTheme.muted, height: 1.4),
                  ),
                  const SizedBox(height: 20),
                  _CodeCard(
                    channel: 'email',
                    icon: Icons.mail_outline,
                    title: 'Email code',
                    sentTo: _session.email,
                    hint: "Not there? Check your spam folder.",
                    verified: _session.emailVerified,
                    session: _session,
                    onVerify: (code) => _verify('email', code),
                  ),
                  if (_session.hasMobileStep) ...[
                    const SizedBox(height: 14),
                    _CodeCard(
                      channel: 'mobile',
                      icon: Icons.sms_outlined,
                      title: 'SMS code',
                      sentTo: _session.mobile!,
                      hint: "The SMS may come from a 2Factor sender name, not "
                          '"Tijori".',
                      verified: _session.mobileVerified,
                      session: _session,
                      onVerify: (code) => _verify('mobile', code),
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (_completing)
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Text('Creating your account and encryption keys…'),
                      ],
                    )
                  else if (_completeError != null) ...[
                    Text(_completeError!,
                        style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: _complete,
                      child: const Text('Try again'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ));
  }
}

class _CodeCard extends StatefulWidget {
  const _CodeCard({
    required this.channel,
    required this.icon,
    required this.title,
    required this.sentTo,
    required this.verified,
    required this.session,
    required this.onVerify,
    this.hint,
  });

  final String channel;
  final IconData icon;
  final String title;
  final String sentTo;

  /// Where to look if the code hasn't arrived.
  final String? hint;
  final bool verified;
  final SignupSession session;
  final Future<void> Function(String code) onVerify;

  @override
  State<_CodeCard> createState() => _CodeCardState();
}

class _CodeCardState extends State<_CodeCard> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;
  int _cooldown = 30; // the first code was just sent
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startCooldown(30);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  void _startCooldown(int seconds) {
    _timer?.cancel();
    setState(() => _cooldown = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _cooldown <= 1) {
        t.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  String _message(ApiException e) {
    if (e.statusCode == 429) {
      return e.message.contains('attempts')
          ? 'Too many wrong tries. Tap "Resend code" for a new one.'
          : 'Please wait a moment before asking for another code.';
    }
    if (e.message.contains('expired')) {
      return 'This code has expired. Tap "Resend code".';
    }
    if (e.message.contains('invalid')) return "That code isn't right.";
    return e.message;
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = 'Enter the 6-digit code');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onVerify(code);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not reach Tijori. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final wait = await context
          .read<AppState>()
          .resendSignupCode(widget.session, widget.channel);
      _code.clear();
      _startCooldown(wait);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('New code sent to ${widget.sentTo}')),
        );
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not reach Tijori. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Surface(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(widget.icon,
                  size: 40,
                  bg: TijoriTheme.softAccent,
                  fg: TijoriTheme.accentInk),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      widget.sentTo,
                      style: const TextStyle(color: TijoriTheme.muted),
                    ),
                    if (widget.hint != null && !widget.verified)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          widget.hint!,
                          style: const TextStyle(
                            color: TijoriTheme.muted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.verified)
                const Icon(Icons.check_circle, color: Color(0xFF1E8E3E)),
            ],
          ),
          if (!widget.verified) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              autofillHints: widget.channel == 'mobile'
                  ? const [AutofillHints.oneTimeCode]
                  : null,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              style: const TextStyle(fontSize: 22, letterSpacing: 8),
              decoration: InputDecoration(
                hintText: '••••••',
                errorText: _error,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              onSubmitted: (_) => _submit(),
              onChanged: (v) {
                if (v.length == 6) _submit();
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  onPressed: _busy || _cooldown > 0 ? null : _resend,
                  child: Text(
                    _cooldown > 0 ? 'Resend in ${_cooldown}s' : 'Resend code',
                  ),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Verify'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
