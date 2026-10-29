import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr/qr.dart';

import '../core/api_client.dart';
import '../core/platform.dart';
import '../models/device_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'lock_screen.dart';
import 'web_trust.dart';

/// "123456" → "123 456", easier to read aloud.
String _spaced(String code) => '${code.substring(0, 3)} ${code.substring(3)}';

/// Draws [data] as a QR code. Drawn here from the `qr` package; nothing is
/// sent anywhere to make it.
class QrCodeView extends StatelessWidget {
  const QrCodeView({super.key, required this.data, this.size = 220});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = QrImage(
        QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(12),
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _QrPainter(image)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / image.moduleCount;
    final paint = Paint()..color = Colors.black;
    for (var r = 0; r < image.moduleCount; r++) {
      for (var c = 0; c < image.moduleCount; c++) {
        if (image.isDark(r, c)) {
          canvas.drawRect(
              Rect.fromLTWH(c * cell, r * cell, cell + 0.3, cell + 0.3), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}

/// On a new device that can't open your details yet: shows a QR code for
/// your phone to scan, then waits for it (ADR-007).
class LinkThisDeviceScreen extends StatefulWidget {
  const LinkThisDeviceScreen({super.key, this.pollEvery = const Duration(seconds: 2)});

  final Duration pollEvery;

  @override
  State<LinkThisDeviceScreen> createState() => _LinkThisDeviceScreenState();
}

class _LinkThisDeviceScreenState extends State<LinkThisDeviceScreen> {
  LinkStart? _start;
  String? _error;
  Timer? _poll;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    setState(() {
      _start = null;
      _error = null;
    });
    try {
      final start = await context.read<AppState>().startLinking();
      if (!mounted) return;
      setState(() => _start = start);
      _poll?.cancel();
      _poll = Timer.periodic(widget.pollEvery, (_) => _check());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> _check() async {
    if (_checking || _start == null) return;
    _checking = true;
    try {
      if (DateTime.now().isAfter(_start!.expiresAt)) {
        throw StateError('This link has expired. Start again.');
      }
      final done = await context.read<AppState>().checkLinking();
      if (done && mounted) {
        _poll?.cancel();
        final messenger = ScaffoldMessenger.of(context);
        if (AppPlatform.isWeb) await askTrustThisBrowser(context);
        if (!mounted) return;
        Navigator.of(context).pop();
        messenger.showSnackBar(const SnackBar(
            content: Text('This device is linked. Your details can be read '
                'here now.')));
      }
    } catch (e) {
      _poll?.cancel();
      if (mounted) {
        setState(() => _error = '$e'.replaceFirst('Bad state: ', ''));
      }
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final start = _start;
    return Scaffold(
      appBar: AppBar(title: const Text('Link with my phone')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_error != null) ...[
            Text(_error!, style: const TextStyle(color: Color(0xFFC5221F))),
            const SizedBox(height: 12),
            FilledButton(onPressed: _begin, child: const Text('Start again')),
          ] else if (start == null)
            const Center(child: CircularProgressIndicator())
          else ...[
            const Text(
              'On your phone, open Tijori → More → Link a device, and scan '
              'this code.',
              style: TextStyle(fontSize: 15.5, height: 1.4),
            ),
            const SizedBox(height: 16),
            Center(child: QrCodeView(data: start.qrData)),
            const SizedBox(height: 12),
            Center(
              child: Text('No camera? Type ${start.typedCode} instead.',
                  style: const TextStyle(color: TijoriTheme.muted)),
            ),
            const SizedBox(height: 22),
            const Text('Your phone will show a number. It must be:',
                textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(
              _spaced(start.matchCode),
              key: const Key('link-match-code'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 2),
            ),
            const SizedBox(height: 6),
            const Text(
              "If it's different, don't approve it on your phone.",
              textAlign: TextAlign.center,
              style: TextStyle(color: TijoriTheme.muted),
            ),
            const SizedBox(height: 22),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 10),
                Text('Waiting for your phone…'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// On a phone that opens your details: links a new device by scanning its
/// QR code (or typing its code), after both show the same number (ADR-007).
class LinkAnotherDeviceScreen extends StatefulWidget {
  const LinkAnotherDeviceScreen({super.key});

  @override
  State<LinkAnotherDeviceScreen> createState() =>
      _LinkAnotherDeviceScreenState();
}

class _LinkAnotherDeviceScreenState extends State<LinkAnotherDeviceScreen> {
  final _code = TextEditingController();
  LinkRequest? _request;
  bool _busy = false;
  bool _done = false;
  bool _mismatch = false;
  String? _error;

  static bool get _canScan =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _read({String? qr, String? typed}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await context
          .read<AppState>()
          .readLinkRequest(qr: qr, typedCode: typed);
      if (mounted) setState(() => _request = r);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _error = e.statusCode == 404
            ? "That code isn't valid or has expired."
            : e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const ScanCodePage()));
    if (raw != null && mounted) await _read(qr: raw);
  }

  Future<void> _approve() async {
    final request = _request!;
    if (AppPlatform.isWeb) {
      // Giving a new device all your details is app-only (ADR-008 §4).
      setState(() => _error = appOnlyMessage);
      return;
    }
    final ok = await confirmWithPassword(context,
        reason: 'Linking a device gives it all your details. Linking needs '
            'your password.');
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<AppState>().approveLink(request);
      if (mounted) setState(() => _done = true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    return Scaffold(
      appBar: AppBar(title: const Text('Link a device')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_done) ...[
            const Icon(Icons.verified_user_outlined,
                size: 48, color: TijoriTheme.accent),
            const SizedBox(height: 12),
            Text(
              '"${request!.deviceName}" is linked. It will open your details '
              'in a few seconds.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done')),
          ] else if (_mismatch) ...[
            const Text(
              "Don't link this device. The numbers should be the same. Start "
              'again on the new device; if they still differ, contact Tijori '
              'support.',
              style: TextStyle(color: Color(0xFFC5221F)),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close')),
          ] else if (request == null) ...[
            const Text(
              'On the new device, sign in to Tijori and choose "Link with my '
              'phone". Then scan the code it shows.',
              style: TextStyle(fontSize: 15.5, height: 1.4),
            ),
            const SizedBox(height: 16),
            if (_canScan)
              FilledButton.icon(
                onPressed: _busy ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scan the code'),
              ),
            const SizedBox(height: 18),
            const Text('Or type the code it shows:'),
            const SizedBox(height: 8),
            TextField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              decoration: const InputDecoration(
                  labelText: 'Code', hintText: 'XXXX-XXXX'),
              onSubmitted: (v) => _busy ? null : _read(typed: v),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: _busy ? null : () => _read(typed: _code.text),
              child: const Text('Continue'),
            ),
          ] else ...[
            Text('Linking "${request.deviceName}"',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            const Text('Does its screen show this number?'),
            const SizedBox(height: 8),
            Text(
              _spaced(request.matchCode),
              key: const Key('link-match-code'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 2),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _busy ? null : _approve,
              child: const Text('Yes, they match'),
            ),
            const SizedBox(height: 6),
            OutlinedButton(
              onPressed:
                  _busy ? null : () => setState(() => _mismatch = true),
              child: const Text("No, they're different"),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(_error!, style: const TextStyle(color: Color(0xFFC5221F))),
          ],
        ],
      ),
    );
  }
}

/// Full-screen camera that returns the first code it reads.
class ScanCodePage extends StatefulWidget {
  const ScanCodePage({super.key, this.title = 'Scan the code'});

  final String title;

  @override
  State<ScanCodePage> createState() => _ScanCodePageState();
}

class _ScanCodePageState extends State<ScanCodePage> {
  var _found = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: MobileScanner(
        onDetect: (capture) {
          final value = capture.barcodes.firstOrNull?.rawValue;
          if (value == null || _found) return;
          _found = true;
          Navigator.of(context).pop(value);
        },
      ),
    );
  }
}
