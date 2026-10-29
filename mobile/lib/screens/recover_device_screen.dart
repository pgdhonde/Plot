import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/crypto_service.dart';
import '../models/recovery_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../core/platform.dart';
import 'emergency_kit_screen.dart';
import 'web_trust.dart';

enum _Step { confirm, code, done }

/// Sets up this device with a backup code (ADR-006): the codes sent to the
/// email and mobile, then one code from the Emergency Kit.
class RecoverDeviceScreen extends StatefulWidget {
  const RecoverDeviceScreen({super.key});

  @override
  State<RecoverDeviceScreen> createState() => _RecoverDeviceScreenState();
}

class _RecoverDeviceScreenState extends State<RecoverDeviceScreen> {
  var _step = _Step.confirm;
  RecoveryStart? _sent;
  DateTime? _sentAt;
  String? _token;
  bool _busy = false;
  String? _error;
  bool _enrolPending = false;
  Timer? _resendTimer;

  final _emailCode = TextEditingController();
  final _mobileCode = TextEditingController();
  final _backupCode = TextEditingController();

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailCode.dispose();
    _mobileCode.dispose();
    _backupCode.dispose();
    super.dispose();
  }

  AppState get _state => context.read<AppState>();

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(ApiException e) => switch (e.statusCode) {
        429 => 'Too many tries. Please wait an hour and try again.',
        _ => e.message,
      };

  /// Back to the start: the email and SMS codes or the token expired.
  void _restart(String why) {
    _emailCode.clear();
    _mobileCode.clear();
    setState(() {
      _step = _Step.confirm;
      _sent = null;
      _token = null;
      _error = why;
    });
  }

  Future<void> _send() => _run(() async {
        try {
          final sent = await _state.startDeviceRecovery();
          setState(() {
            _sent = sent;
            _sentAt = DateTime.now();
          });
          // Enables "Send new codes" after a minute.
          _resendTimer?.cancel();
          _resendTimer = Timer(const Duration(seconds: 60), () {
            if (mounted) setState(() {});
          });
        } on ApiException catch (e) {
          setState(() => _error = _message(e));
        }
      });

  Future<void> _verify() => _run(() async {
        try {
          final token = await _state.verifyDeviceRecovery(
            recoveryId: _sent!.recoveryId,
            emailCode: _emailCode.text,
            mobileCode: _sent!.needsSmsCode ? _mobileCode.text : null,
          );
          setState(() {
            _token = token;
            _step = _Step.code;
          });
        } on ApiException catch (e) {
          if (e.statusCode == 410 || e.statusCode == 404) {
            _restart('Those codes have expired. Send new ones.');
          } else if (e.statusCode == 400) {
            setState(() => _error = _sent!.needsSmsCode
                ? "The codes don't match. Check both and try again."
                : "The code doesn't match. Check it and try again.");
          } else {
            setState(() => _error = _message(e));
          }
        }
      });

  Future<void> _unlock() async {
    if (CryptoService.normalizeBackupCode(_backupCode.text) == null) {
      // Checked here so a typo never uses up one of the limited tries.
      setState(() => _error = "That isn't a backup code. Codes have 20 "
          'letters and numbers, like K7QF-2M9D-XR4T-8BHW-3NPA.');
      return;
    }
    await _run(() async {
      try {
        await _state.recoverWithBackupCode(
            recoveryToken: _token!, code: _backupCode.text);
        _backupCode.clear();
        setState(() => _step = _Step.done);
        if (AppPlatform.isWeb && mounted) await askTrustThisBrowser(context);
      } on DeviceEnrolmentPending {
        _backupCode.clear();
        setState(() {
          _enrolPending = true;
          _step = _Step.done;
        });
      } on ApiException catch (e) {
        if (e.statusCode == 403) {
          _restart('That took too long. Send new codes to start again.');
        } else if (e.statusCode == 404) {
          setState(() => _error =
              "That backup code isn't valid or was already used. Try "
              'another code from your Emergency Kit.');
        } else {
          setState(() => _error = _message(e));
        }
      } catch (_) {
        setState(() => _error = "This device couldn't be set up with that "
            'code. Nothing was changed.');
      }
    });
  }

  Future<void> _retryEnrolment() => _run(() async {
        try {
          await _state.finishDeviceEnrolment();
          setState(() => _enrolPending = false);
        } catch (_) {
          setState(() => _error = "Still couldn't reach Tijori. Your details "
              'can be read; try again when you are online.');
        }
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Set up this device')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          _StepDots(step: _step.index),
          const SizedBox(height: 20),
          ...switch (_step) {
            _Step.confirm => _confirm(),
            _Step.code => _code(),
            _Step.done => _done(),
          },
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(_error!, style: const TextStyle(color: Color(0xFFC5221F))),
          ],
        ],
      ),
    );
  }

  List<Widget> _confirm() {
    final sent = _sent;
    final canResend = _sentAt == null ||
        DateTime.now().difference(_sentAt!) >= const Duration(seconds: 60);
    return [
      const Text("First, confirm it's you",
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(
        _state.smsEnabled
            ? "We'll send a code to your email and another to your mobile."
            : "We'll send a code to your email.",
        style: const TextStyle(color: TijoriTheme.muted),
      ),
      const SizedBox(height: 16),
      if (sent == null)
        FilledButton(
          onPressed: _busy ? null : _send,
          child: Text(_busy ? 'Sending…' : 'Send codes'),
        )
      else ...[
        Text(sent.needsSmsCode
            ? 'We sent codes to ${sent.emailHint} and ${sent.mobileHint}.'
            : 'We sent a code to ${sent.emailHint}.'),
        const SizedBox(height: 12),
        _otpField(_emailCode, 'Code from your email'),
        if (sent.needsSmsCode) ...[
          const SizedBox(height: 10),
          _otpField(_mobileCode, 'Code from your SMS'),
        ],
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _busy ? null : _verify,
          child: Text(_busy ? 'Checking…' : 'Continue'),
        ),
        TextButton(
          onPressed: _busy || !canResend ? null : _send,
          child: Text(canResend ? 'Send new codes' : 'Send new codes in a minute'),
        ),
      ],
    ];
  }

  Widget _otpField(TextEditingController c, String label) => TextField(
        controller: c,
        keyboardType: TextInputType.number,
        maxLength: 6,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label, counterText: ''),
      );

  List<Widget> _code() => [
        const Text('Now enter a backup code',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        const Text(
          'Use any code from your Emergency Kit that you haven\'t crossed '
          'off. Each code works once.',
          style: TextStyle(color: TijoriTheme.muted),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _backupCode,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 17),
          decoration: const InputDecoration(
            labelText: 'Backup code',
            hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX',
          ),
          onSubmitted: (_) => _busy ? null : _unlock(),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _busy ? null : _unlock,
          child: Text(_busy ? 'Opening your keys…' : 'Use this code'),
        ),
      ];

  List<Widget> _done() {
    final left = context.watch<AppState>().backupCodes?.unused;
    return [
      const Icon(Icons.verified_user_outlined,
          size: 48, color: TijoriTheme.accent),
      const SizedBox(height: 12),
      const Text('This device is set up',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(
        '${left == null ? 'Your' : '$left backup codes left. Your'} '
        'details can be read here now. Cross off the code you used.',
      ),
      if (_enrolPending) ...[
        const SizedBox(height: 14),
        const Text(
          "Tijori couldn't be told about this device yet, so the code isn't "
          'marked as used.',
          style: TextStyle(color: Color(0xFFB26A00)),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _busy ? null : _retryEnrolment,
          child: const Text('Try again'),
        ),
      ],
      const SizedBox(height: 18),
      OutlinedButton.icon(
        onPressed: _enrolPending ? null : () => openEmergencyKit(context),
        icon: const Icon(Icons.refresh),
        label: const Text('Make new codes'),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Done'),
      ),
    ];
  }
}

class _StepDots extends StatelessWidget {
  const _StepDots({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    const labels = ["It's you", 'Backup code', 'Done'];
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Column(
              children: [
                Container(
                  height: 4,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: i <= step ? TijoriTheme.accent : TijoriTheme.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 6),
                Text(labels[i],
                    style: TextStyle(
                      fontSize: 12,
                      color: i == step ? null : TijoriTheme.muted,
                    )),
              ],
            ),
          ),
      ],
    );
  }
}
