import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_lock.dart';
import '../core/emergency_kit_pdf.dart';
import '../core/platform.dart';
import '../core/screen_security.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';
import 'lock_screen.dart';

/// Shows the system print dialog for the kit; it also offers "Save as PDF".
/// Replaceable in tests.
typedef KitPrinter = Future<void> Function(Uint8List pdf);

// The print dialog takes Tijori to the background; that shouldn't lock it.
Future<void> _systemPrint(Uint8List pdf) =>
    OutsideApp.run(() => Printing.layoutPdf(
          name: 'Tijori Emergency Kit',
          onLayout: (_) async => pdf,
        ));

/// Makes new backup codes and shows the Emergency Kit. Uses [password] if
/// given (right after signup), otherwise asks for it. Old codes stop
/// working.
Future<void> openEmergencyKit(
  BuildContext context, {
  String? password,
  bool atSignup = false,
  KitPrinter printer = _systemPrint,
}) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  if (AppPlatform.isWeb) {
    // App-only (ADR-008 §4).
    messenger.showSnackBar(const SnackBar(content: Text(appOnlyMessage)));
    return;
  }
  final pw = password ??
      await askPassword(context,
          reason: 'New backup codes replace any you made before.');
  if (pw == null || pw.isEmpty) return;
  List<String> codes;
  try {
    codes = await state.createBackupCodes(pw);
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(
      content: Text(e.statusCode == 403
          ? 'Wrong password. Your old codes still work.'
          : "Couldn't make backup codes: ${e.message}"),
    ));
    return;
  } catch (e) {
    messenger.showSnackBar(
        SnackBar(content: Text("Couldn't make backup codes: $e")));
    return;
  }
  await navigator.push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => EmergencyKitScreen(
      codes: codes,
      email: state.email,
      atSignup: atSignup,
      printer: printer,
    ),
  ));
}

/// The 10 backup codes, shown once (ADR-006).
class EmergencyKitScreen extends StatefulWidget {
  const EmergencyKitScreen({
    super.key,
    required this.codes,
    required this.email,
    this.atSignup = false,
    this.printer = _systemPrint,
  });

  final List<String> codes;
  final String email;
  final bool atSignup;
  final KitPrinter printer;

  @override
  State<EmergencyKitScreen> createState() => _EmergencyKitScreenState();
}

class _EmergencyKitScreenState extends State<EmergencyKitScreen> {
  final _check = TextEditingController();
  Timer? _clearClipboard;
  bool _printing = false;

  /// The confirmation asks for the last 4 characters of code 3.
  String get _expected => widget.codes[2].substring(widget.codes[2].length - 4);

  bool get _confirmed =>
      _check.text.trim().toUpperCase().replaceAll(' ', '') == _expected;

  @override
  void dispose() {
    _check.dispose();
    // The clipboard timer keeps running so the codes are still cleared.
    super.dispose();
  }

  Future<void> _print() async {
    setState(() => _printing = true);
    try {
      final pdf = await buildEmergencyKitPdf(
        codes: widget.codes,
        email: widget.email,
        createdOn: DateTime.now(),
      );
      await widget.printer(pdf);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Couldn't open the print dialog: $e")));
      }
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _copy() async {
    final text = [
      'Tijori backup codes for ${widget.email}',
      for (final (i, c) in widget.codes.indexed) '${i + 1}. $c',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    // Cleared after a minute if it still holds the codes.
    _clearClipboard?.cancel();
    _clearClipboard = Timer(const Duration(seconds: 60), () async {
      final now = await Clipboard.getData(Clipboard.kTextPlain);
      if (now?.text == text) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Copied. Paste it into your password manager now — '
            'the clipboard is cleared in 1 minute.'),
      ));
    }
  }

  void _done() {
    if (widget.atSignup) context.read<AppState>().finishSignupKit();
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Emergency Kit saved. Keep it safe.')));
  }

  Future<void> _skip() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Skip the Emergency Kit?'),
        content: const Text(
          'Without it, losing this phone means losing everything in Tijori — '
          'nobody, not even Tijori, can recover it. You can make a kit later '
          'from the reminder on your home screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Go back'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Skip for now'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    context.read<AppState>().finishSignupKit();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        widget.atSignup ? _skip() : _confirmLeave();
      },
      child: LavenderPage(
          child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Your Emergency Kit')),
        // No screenshots of the codes (ADR-009).
        body: SecureContent(
          screenshotWarning: "Screenshots of backup codes aren't safe. "
              'Delete it from your photos and keep the printed kit instead.',
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
            children: [
              Center(
                child: Image.asset('assets/images/art_emergency_kit.png',
                    width: 120, height: 120, excludeFromSemantics: true),
              ),
              const SizedBox(height: 8),
              const Text(
                'If you lose this phone, these codes get you back in. '
                'Save or print them now and keep them somewhere safe.',
                style: TextStyle(fontSize: 15.5, height: 1.4),
              ),
              const SizedBox(height: 6),
              const Text(
                'Each code works once. You will not see them again.',
                style: TextStyle(color: TijoriTheme.muted),
              ),
              const SizedBox(height: 18),
              Surface(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, c) {
                        final perRow = c.maxWidth >= 420 ? 2 : 1;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final (i, code) in widget.codes.indexed)
                              SizedBox(
                                width: (c.maxWidth - (perRow - 1) * 10) / perRow,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF7F5FF),
                                    border: Border.all(color: TijoriTheme.line),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 26,
                                        child: Text('${i + 1}.',
                                            style: const TextStyle(
                                                color: TijoriTheme.muted)),
                                      ),
                                      Flexible(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            code,
                                            style: const TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 16.5,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: _printing ? null : _print,
                      icon: const Icon(Icons.print_outlined),
                      label: Text(_printing ? 'Preparing…' : 'Save or print'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _copy,
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('Copy codes'),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Best kept on paper (a bank locker or with your will) and in a '
                      'password manager. Never in your photos.',
                      style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Surface(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Check you saved them',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    const Text('Type the last 4 characters of code 3.',
                        style: TextStyle(color: TijoriTheme.muted)),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _check,
                      textCapitalization: TextCapitalization.characters,
                      maxLength: 4,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Last 4 characters of code 3',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _confirmed ? _done : null,
                      child: const Text("I've saved my Emergency Kit"),
                    ),
                  ],
                ),
              ),
              if (widget.atSignup) ...[
                const SizedBox(height: 4),
                TextButton(onPressed: _skip, child: const Text('Skip for now')),
              ],
            ],
          ),
        ),
      )),
    );
  }

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave without saving?'),
        content: const Text(
            'Your new codes are already active and your old ones no longer '
            'work. If you leave without saving these, make new codes again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Stay')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Leave')),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }
}

/// Home-screen reminder while there is no usable Emergency Kit: a violet
/// card with the kit illustration and a cream "Save now" pill.
class EmergencyKitBanner extends StatelessWidget {
  const EmergencyKitBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(24);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF8C6CF7), Color(0xFF5B3FD9)],
          ),
          boxShadow: const [
            BoxShadow(
                color: Color(0x406A4FE6), blurRadius: 22, offset: Offset(0, 8)),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: () => openEmergencyKit(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Row(
                children: [
                  Image.asset(
                    'assets/images/art_emergency_kit.png',
                    width: 64,
                    height: 64,
                    excludeFromSemantics: true,
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Save your Emergency Kit.',
                            style: TextStyle(
                                fontFamily: 'serif',
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                height: 1.15,
                                color: Colors.white)),
                        SizedBox(height: 3),
                        Text(
                          'Without it, losing this phone means losing your '
                          'data.',
                          style: TextStyle(
                              fontSize: 12.5,
                              height: 1.3,
                              color: Color(0xE6FFFFFF)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: const ShapeDecoration(
                      color: Color(0xFFFFF3E3),
                      shape: StadiumBorder(),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Save now',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF3B2A86))),
                        SizedBox(width: 4),
                        Icon(Icons.arrow_forward_rounded,
                            size: 15, color: Color(0xFF3B2A86)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// More → Security → Recovery: codes left, make new codes, where it's kept.
class RecoverySettingsScreen extends StatefulWidget {
  const RecoverySettingsScreen({super.key});

  @override
  State<RecoverySettingsScreen> createState() => _RecoverySettingsScreenState();
}

class _RecoverySettingsScreenState extends State<RecoverySettingsScreen> {
  static const _places = [
    'Bank locker',
    'Home safe',
    'With my will',
    'Password manager',
    'Somewhere else',
  ];
  String? _where;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    state.loadBackupCodeStatus();
    state.store.readKitLocation().then((w) {
      if (mounted) setState(() => _where = w);
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = context.watch<AppState>().backupCodes;
    final made = status?.createdAt;
    return Scaffold(
      appBar: AppBar(title: const Text('Recovery')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: ListTile(
              leading: Icon(
                status == null || status.none
                    ? Icons.error_outline
                    : Icons.verified_user_outlined,
                color: status == null || status.none || status.runningLow
                    ? const Color(0xFFB26A00)
                    : TijoriTheme.accent,
              ),
              title: Text(status == null
                  ? 'Checking your backup codes…'
                  : status.none
                      ? 'No Emergency Kit yet'
                      : '${status.unused} of ${status.total} backup codes left'),
              subtitle: Text(made == null
                  ? 'Make one so you can get back in if you lose this phone.'
                  : 'Made ${DateFormat('d MMM yyyy').format(made.toLocal())}'
                      '${status!.runningLow ? ' · running low — make new codes' : ''}'),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => openEmergencyKit(context),
            icon: const Icon(Icons.refresh),
            label: Text(status == null || status.none
                ? 'Make my Emergency Kit'
                : 'Make new codes'),
          ),
          const SizedBox(height: 6),
          const Text(
            'New codes replace the old ones, which stop working at once.',
            style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted),
          ),
          const Divider(height: 36),
          const Text('Where is your kit kept?',
              style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('A reminder for you only. Stored on this phone.',
              style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in _places)
                ChoiceChip(
                  label: Text(p),
                  selected: _where == p,
                  onSelected: (_) async {
                    await context.read<AppState>().store.saveKitLocation(p);
                    if (mounted) setState(() => _where = p);
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
