import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/inbox_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// The user's permanent Tijori ID with Copy and a pause switch (ADR-022).
/// There is no Replace or Turn off: only Tijori support replaces an ID.
/// Callers put it in their own card.
class TijoriIdPanel extends StatefulWidget {
  const TijoriIdPanel({super.key, required this.info, required this.onChanged});

  final TijoriIdInfo info;
  final ValueChanged<TijoriIdInfo> onChanged;

  @override
  State<TijoriIdPanel> createState() => _TijoriIdPanelState();
}

class _TijoriIdPanelState extends State<TijoriIdPanel> {
  bool _busy = false;

  Future<void> _setPaused(bool paused) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final info = await context.read<AppState>().setTijoriIdPaused(paused);
      widget.onChanged(info);
      messenger.showSnackBar(SnackBar(
          content: Text(paused
              ? 'Partner requests paused'
              : 'Partners can reach you again')));
    } catch (_) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not change this. Try again.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.info.id;
    final paused = widget.info.paused;
    return Column(
      key: const ValueKey('tijori-id-panel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Your Tijori ID',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        const Text(
          'Give this to your CA, advisor, builder, bank or insurer instead of '
          'your email. They use it to ask to connect and to send you '
          'documents, encrypted so only you can open them. Your Tijori ID '
          "stays the same; you can pause partner requests at any time.",
          style: TextStyle(color: TijoriTheme.muted),
        ),
        const SizedBox(height: 12),
        if (id == null)
          const Text(
            'Your Tijori ID appears here once encryption is set up on this '
            'device.',
            style: TextStyle(color: TijoriTheme.muted),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  id,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                    color: paused ? TijoriTheme.muted : null,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: id));
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Tijori ID copied')));
                },
              ),
            ],
          ),
          SwitchListTile(
            key: const ValueKey('pause-partner-requests'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Pause partner requests'),
            subtitle: Text(paused
                ? "Partners can't connect or send you anything until you turn "
                    'this off. Documents already waiting stay in your inbox.'
                : 'Turn on to stop partners connecting or sending, without '
                    'changing your Tijori ID.'),
            value: paused,
            onChanged: _busy ? null : _setPaused,
          ),
        ],
      ],
    );
  }
}
