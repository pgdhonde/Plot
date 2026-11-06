import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/confirm_pictures.dart';
import '../models/contact_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'link_device_screen.dart';

String _first(ContactItem c) => c.displayName.split(' ').first;

/// "Confirm it's really Asha" (ADR-007 Part 4): checks, together or on a
/// call, that what you share reaches only their phone.
class ConfirmPersonScreen extends StatefulWidget {
  const ConfirmPersonScreen({super.key, required this.contact});

  final ContactItem contact;

  @override
  State<ConfirmPersonScreen> createState() => _ConfirmPersonScreenState();
}

enum _Result { confirmed, different }

class _ConfirmPersonScreenState extends State<ConfirmPersonScreen> {
  var _onCall = false;
  var _language = 'en';
  _Result? _result;
  late final Future<List<ConfirmPicture>> _pictures =
      context.read<AppState>().confirmPicturesWith(widget.contact);

  static bool get _canScan =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _scan() async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) =>
            ScanCodePage(title: "Scan ${_first(widget.contact)}'s code")));
    if (raw == null) return;
    try {
      final ok = await state.checkConfirmQr(widget.contact, raw);
      if (mounted) {
        setState(() => _result = ok ? _Result.confirmed : _Result.different);
      }
    } on FormatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _answer(bool match) async {
    final state = context.read<AppState>();
    if (match) {
      await state.markConfirmed(widget.contact, how: 'on a call');
    } else {
      await state.markNotMatching(widget.contact);
    }
    if (mounted) {
      setState(() => _result = match ? _Result.confirmed : _Result.different);
    }
  }

  Future<void> _remind() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<AppState>().requestConfirmation(widget.contact);
      messenger.showSnackBar(SnackBar(
          content: Text('${_first(widget.contact)} will get a notification '
              'to open Tijori.')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text("Couldn't send the reminder. Try again later.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.contact;
    final name = _first(c);
    return Scaffold(
      appBar: AppBar(title: Text("Confirm it's really $name")),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: switch (_result) {
          _Result.confirmed => [
              const Icon(Icons.verified_outlined,
                  size: 56, color: TijoriTheme.accent),
              const SizedBox(height: 12),
              Text("Confirmed — it's really $name",
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text('What you share now reaches only $name\'s phone.',
                  textAlign: TextAlign.center),
              const SizedBox(height: 20),
              FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done')),
            ],
          _Result.different => [
              const Icon(Icons.gpp_maybe_outlined,
                  size: 56, color: Color(0xFFC5221F)),
              const SizedBox(height: 12),
              const Text("Don't share yet",
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                'The pictures should be the same. This can happen if one of '
                'you just reset your account. Try again together; if they '
                'still differ, contact Tijori support. Sharing with $name is '
                'paused until then.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              OutlinedButton(
                  onPressed: () => setState(() => _result = null),
                  child: const Text('Try again')),
            ],
          null => [
              Text('So what you share reaches only $name\'s phone. Takes 30 '
                  'seconds.'),
              const SizedBox(height: 14),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                      value: false,
                      icon: Icon(Icons.people_outline),
                      label: Text('Together')),
                  ButtonSegment(
                      value: true,
                      icon: Icon(Icons.call_outlined),
                      label: Text('On a call')),
                ],
                selected: {_onCall},
                onSelectionChanged: (v) => setState(() => _onCall = v.first),
              ),
              const SizedBox(height: 18),
              if (!_onCall) ...[
                Text('Ask $name to open Tijori → People → you → Confirm. Show '
                    'them this code, and scan theirs.'),
                const SizedBox(height: 14),
                Center(
                    child: QrCodeView(
                        data: context.read<AppState>().confirmQrFor(c),
                        size: 200)),
                const SizedBox(height: 14),
                if (_canScan)
                  FilledButton.icon(
                    onPressed: _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text("Scan $name's code"),
                  )
                else
                  Text(
                    "This device can't scan. $name can scan yours, or use "
                    '"On a call".',
                    style: const TextStyle(color: TijoriTheme.muted),
                  ),
              ] else ...[
                Text('Call $name. Both phones show 4 pictures — read them '
                    'aloud to each other.'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (code, label) in const [
                      ('en', 'English'),
                      ('hi', 'हिंदी'),
                      ('mr', 'मराठी'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _language == code,
                        onSelected: (_) => setState(() => _language = code),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                FutureBuilder<List<ConfirmPicture>>(
                  future: _pictures,
                  builder: (context, snap) => !snap.hasData
                      ? const Center(child: CircularProgressIndicator())
                      : Row(
                          key: const Key('confirm-pictures'),
                          children: [
                            for (final p in snap.data!)
                              Expanded(
                                child: Column(
                                  children: [
                                    Text(p.emoji,
                                        style: const TextStyle(fontSize: 40)),
                                    const SizedBox(height: 4),
                                    Text(p.word(_language),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                ),
                const SizedBox(height: 20),
                FilledButton(
                    onPressed: () => _answer(true),
                    child: const Text('Yes, they match')),
                const SizedBox(height: 6),
                OutlinedButton(
                    onPressed: () => _answer(false),
                    child: const Text("No, they're different")),
                const SizedBox(height: 8),
                const Text(
                  'Compare by voice or face to face — never by sending the '
                  'pictures in a message.',
                  style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted),
                ),
              ],
              const SizedBox(height: 18),
              TextButton.icon(
                onPressed: _remind,
                icon: const Icon(Icons.notifications_outlined),
                label: Text('Ask $name to open Tijori'),
              ),
            ],
        },
      ),
    );
  }
}

/// The badge text for [c], or null when there's nothing to confirm.
String? confirmBadge(AppState state, ContactItem c) {
  return switch (state.confirmStateOf(c)) {
    ConfirmState.notOnTijori => null,
    ConfirmState.notConfirmed => 'Not confirmed yet',
    ConfirmState.paused => 'Sharing paused — confirm again',
    ConfirmState.confirmed => () {
        final conf = state.confirmations[c.userId]!;
        return 'Confirmed ${conf.how} · '
            '${DateFormat('d MMM').format(conf.at.toLocal())}';
      }(),
  };
}

/// What a confirmation means, in plain words.
Future<void> showConfirmedInfo(BuildContext context, ContactItem c) {
  final name = _first(c);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text("It's really $name"),
      content: Text(
        "You and $name compared your phones, so Tijori knows what you share "
        "reaches only $name's phone. If $name's account is ever reset, "
        "Tijori pauses sharing with them until you confirm again.",
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
      ],
    ),
  );
}

/// Before the first share with someone not confirmed yet: offers to
/// confirm. True to go ahead with the share.
Future<bool> confirmBeforeSharing(BuildContext context, String email,
    {required String what}) async {
  // Switched off for now (features.dart): share without asking. A person
  // whose key changed is still blocked by the safeguard.
  if (!confirmPeopleEnabled) return true;
  final state = context.read<AppState>();
  final c = await state.askBeforeSharingWith(email);
  if (c == null || !context.mounted) return true;
  final name = _first(c);
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text("Confirm it's really $name?"),
      content: Text('Before you share $what with $name — take 30 seconds to '
          "confirm it's really $name's phone."),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, 'share'),
            child: const Text('Share anyway')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, 'confirm'),
            child: const Text('Confirm now')),
      ],
    ),
  );
  if (choice == 'confirm' && context.mounted) {
    await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ConfirmPersonScreen(contact: c)));
    return context.mounted && state.confirmStateOf(c) == ConfirmState.confirmed;
  }
  return choice == 'share';
}
