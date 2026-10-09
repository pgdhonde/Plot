import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/inbox_models.dart';
import '../models/share_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/share_widgets.dart';

/// Documents sent by vendors (builders, banks, insurers…) to the user's
/// Tijori ID. Nothing becomes a record until the user accepts it.
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  bool _loading = true;
  String? _tijoriId;
  List<InboxItem> _items = [];
  List<SharedWithMeItem> _shared = [];
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    try {
      final results = await Future.wait([
        state.loadTijoriId(),
        state.loadInbox(),
        state.loadSharedWithMe(),
      ]);
      if (!mounted) return;
      setState(() {
        _tijoriId = results[0] as String?;
        _items = results[1] as List<InboxItem>;
        _shared = results[2] as List<SharedWithMeItem>;
      });
    } catch (e) {
      _toast('Could not load inbox');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _rotate() async {
    if (_tijoriId != null &&
        !await _confirm(
          'Replace Tijori ID?',
          'Your current ID will stop working. Vendors who have it will need the new one.',
          'Replace',
        )) {
      return;
    }
    if (!mounted) return;
    try {
      final id = await context.read<AppState>().rotateTijoriId();
      if (mounted) setState(() => _tijoriId = id);
    } catch (_) {
      _toast('Could not create a Tijori ID');
    }
  }

  Future<void> _revoke() async {
    if (!await _confirm(
      'Stop receiving documents?',
      'Vendors will no longer be able to send anything to your Tijori ID.',
      'Stop',
    )) {
      return;
    }
    if (!mounted) return;
    try {
      await context.read<AppState>().revokeTijoriId();
      if (mounted) setState(() => _tijoriId = null);
    } catch (_) {
      _toast('Could not turn off your Tijori ID');
    }
  }

  Future<void> _decide(InboxItem item, {required bool accept}) async {
    setState(() => _busyId = item.id);
    final state = context.read<AppState>();
    try {
      if (accept) {
        await state.acceptDelivery(item.id);
      } else {
        await state.rejectDelivery(item.id);
      }
      if (!mounted) return;
      setState(() => _items = _items.where((i) => i.id != item.id).toList());
      _toast(accept
          ? 'Saved to ${state.categoryName(item.category)}'
          : 'Rejected');
    } catch (_) {
      _toast(accept ? 'Could not save this document' : 'Could not reject');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Inbox')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  _TijoriIdCard(
                    tijoriId: _tijoriId,
                    onRotate: _rotate,
                    onRevoke: _revoke,
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Waiting for you',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  if (_items.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'Nothing new. Documents vendors send to your Tijori ID '
                          'will appear here for you to review.',
                          style: TextStyle(color: TijoriTheme.muted),
                        ),
                      ),
                    )
                  else
                    for (final item in _items)
                      _DeliveryCard(
                        item: item,
                        busy: _busyId == item.id,
                        onAccept: () => _decide(item, accept: true),
                        onReject: () => _decide(item, accept: false),
                      ),
                  const SizedBox(height: 24),
                  const Text(
                    'Shared with you',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  if (_shared.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'When someone shares a record with you, it appears '
                          'here. Only the details they chose are visible.',
                          style: TextStyle(color: TijoriTheme.muted),
                        ),
                      ),
                    )
                  else
                    Card(
                      child: Column(
                        children: [
                          for (final s in _shared)
                            ListTile(
                              leading: const Icon(Icons.folder_shared_outlined),
                              title: Text(
                                s.title.isEmpty
                                    ? context
                                        .read<AppState>()
                                        .categoryName(s.category)
                                    : s.title,
                              ),
                              subtitle: Text(
                                'From ${s.sharedBy} · ${s.fields.length} '
                                '${s.fields.length == 1 ? 'detail' : 'details'}',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => SharedRecordScreen(item: s),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

class _TijoriIdCard extends StatelessWidget {
  const _TijoriIdCard({
    required this.tijoriId,
    required this.onRotate,
    required this.onRevoke,
  });

  final String? tijoriId;
  final VoidCallback onRotate;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final id = tijoriId;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Your Tijori ID',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'Give this to a builder, bank or insurer instead of your email. '
              'They can send documents here, encrypted so only you can open '
              'them. You can replace or turn it off at any time.',
              style: TextStyle(color: TijoriTheme.muted),
            ),
            const SizedBox(height: 14),
            if (id == null)
              FilledButton.icon(
                onPressed: onRotate,
                icon: const Icon(Icons.badge_outlined),
                label: const Text('Create my Tijori ID'),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      id,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy',
                    icon: const Icon(Icons.copy),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: id));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Tijori ID copied')),
                      );
                    },
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                      onPressed: onRotate, child: const Text('Replace ID')),
                  TextButton(
                      onPressed: onRevoke, child: const Text('Turn off')),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DeliveryCard extends StatefulWidget {
  const _DeliveryCard({
    required this.item,
    required this.busy,
    required this.onAccept,
    required this.onReject,
  });

  final InboxItem item;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  State<_DeliveryCard> createState() => _DeliveryCardState();
}

class _DeliveryCardState extends State<_DeliveryCard> {
  Map<String, String>? _preview;

  Future<void> _open() async {
    // Decrypted here, on this device, only when the user asks to look.
    final values =
        await context.read<AppState>().decryptFields(widget.item.fields);
    if (mounted) setState(() => _preview = values);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final state = context.read<AppState>();
    final preview = _preview;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.title.isEmpty
                  ? state.categoryName(item.category)
                  : item.title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'From ${item.partnerName} · ${state.categoryName(item.category)}'
              '${item.subtype.isEmpty ? '' : ' · ${item.subtype}'}',
              style: const TextStyle(color: TijoriTheme.muted),
            ),
            const SizedBox(height: 10),
            if (preview == null)
              TextButton.icon(
                onPressed: _open,
                icon: const Icon(Icons.lock_open_outlined),
                label: Text('View ${item.fields.length} details'),
              )
            else
              for (final entry in preview.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${entry.key}: ',
                          style: const TextStyle(color: TijoriTheme.muted),
                        ),
                        TextSpan(text: entry.value),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: widget.busy ? null : widget.onReject,
                  child: const Text('Reject'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: widget.busy ? null : widget.onAccept,
                  child: Text(widget.busy ? 'Saving…' : 'Save to Tijori'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
