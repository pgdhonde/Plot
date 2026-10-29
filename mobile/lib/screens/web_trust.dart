import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme.dart';

/// "Trust this browser?" (ADR-008), asked once the browser can open your
/// details. Yes keeps the root key here under the browser's storage lock;
/// No keeps nothing, and closing the tab forgets everything.
Future<void> askTrustThisBrowser(BuildContext context) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final trust = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('Trust this browser?'),
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Yes — my own computer',
              style: TextStyle(fontWeight: FontWeight.w700)),
          Text('Next time, your Tijori password opens your details here. '
              'Your key is kept locked inside this browser.'),
          SizedBox(height: 12),
          Text('No — a shared or office computer',
              style: TextStyle(fontWeight: FontWeight.w700)),
          Text('Nothing is kept. Closing this tab forgets everything.'),
          SizedBox(height: 12),
          Text(
            'Either way, Tijori locks after 10 minutes without use and signs '
            'you out after 12 hours.',
            style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('No, shared computer'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Yes, my computer'),
        ),
      ],
    ),
  );
  if (trust != true) return;
  try {
    await state.trustThisBrowser();
    messenger.showSnackBar(const SnackBar(
        content: Text('This browser will remember you. Your password opens '
            'your details here.')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(
        content: Text("Couldn't keep this browser: $e. It stays temporary.")));
  }
}
