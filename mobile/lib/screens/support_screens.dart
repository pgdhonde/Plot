import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/partner_models.dart';
import '../models/support_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';
import 'delete_account_screen.dart';
import 'download_data_screen.dart';
import 'your_consents_screen.dart';

/// Messages and rights requests to Tijori (ADR-017 slice 2). Behind the
/// server's TIJORI_SUPPORT switch: callers check
/// [AppState.checkSupportAvailable] before showing the way in.

String _date(DateTime d) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final l = d.toLocal();
  return '${l.day} ${months[l.month - 1]} ${l.year}';
}

String _errorText(Object e, String fallback) =>
    e is ApiException && e.statusCode == 429 ? e.message : fallback;

Widget _page(List<Widget> children) => ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
      children: [
        ContentWidth(
          max: 760,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    );

class _Warning extends StatelessWidget {
  const _Warning(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('support-readable-warning'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF7E6),
          border: Border.all(color: const Color(0xFFF2D49B)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.visibility_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(text)),
          ],
        ),
      );
}

// =============================================================================
// Messages to Tijori
// =============================================================================

class MessagesToTijoriScreen extends StatefulWidget {
  const MessagesToTijoriScreen({super.key, this.firms = const []});

  /// Firms the customer can name in a "Problem with a firm" message.
  final List<PartnerConnection> firms;

  @override
  State<MessagesToTijoriScreen> createState() => _MessagesToTijoriScreenState();
}

class _MessagesToTijoriScreenState extends State<MessagesToTijoriScreen> {
  List<SupportThread>? _threads;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final threads = await context.read<AppState>().loadSupportThreads();
      if (mounted) {
        setState(() {
          _threads = threads;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load your messages.');
    }
  }

  Future<void> _new() async {
    final sent = await Navigator.of(context).push<SupportThread>(
      MaterialPageRoute(
          builder: (_) => NewSupportMessageScreen(firms: widget.firms)),
    );
    if (sent != null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final threads = _threads;
    return Scaffold(
      appBar: AppBar(title: const Text('Messages to Tijori')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _new,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('New message'),
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : threads == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _page([
                    const Text(
                      'Questions, privacy concerns and formal grievances go to '
                      "Tijori's Grievance Officer. $grievanceResponseNote",
                      style: TextStyle(color: TijoriTheme.muted, height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    if (threads.isEmpty)
                      const Surface(
                          child: Text('No messages yet.',
                              style: TextStyle(color: TijoriTheme.muted)))
                    else
                      for (final t in threads)
                        Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            title: Text(t.subject),
                            subtitle: Text(
                                '${t.reference} · ${t.kindLabel} · ${_date(t.updatedAt)}'),
                            trailing: Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(supportStatusLabel(t.status)),
                            ),
                            onTap: () async {
                              await Navigator.of(context).push(MaterialPageRoute(
                                  builder: (_) =>
                                      SupportThreadScreen(threadId: t.id)));
                              await _load();
                            },
                          ),
                        ),
                  ]),
                ),
    );
  }
}

class NewSupportMessageScreen extends StatefulWidget {
  const NewSupportMessageScreen(
      {super.key, this.firms = const [], this.kind = 'general', this.firmId});

  final List<PartnerConnection> firms;
  final String kind;
  final String? firmId;

  @override
  State<NewSupportMessageScreen> createState() =>
      _NewSupportMessageScreenState();
}

class _NewSupportMessageScreenState extends State<NewSupportMessageScreen> {
  late String _kind = widget.kind;
  late String? _firm = widget.firmId;
  final _subject = TextEditingController();
  final _body = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _subject.dispose();
    _body.dispose();
    super.dispose();
  }

  bool get _ready =>
      _subject.text.trim().isNotEmpty && _body.text.trim().isNotEmpty;

  Future<void> _send() async {
    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final t = await context.read<AppState>().sendSupportMessage(
            kind: _kind,
            subject: _subject.text.trim(),
            body: _body.text.trim(),
            partnerId: _kind == 'partner' ? _firm : null,
          );
      messenger.showSnackBar(
          SnackBar(content: Text('Sent. Your reference is ${t.reference}.')));
      if (mounted) Navigator.of(context).pop(t);
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(_errorText(e, 'Could not send. Try again.'))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New message to Tijori')),
      body: _page([
        const _Warning(supportReadableWarning),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _kind,
          decoration: const InputDecoration(labelText: 'About'),
          items: [
            for (final e in supportKinds.entries)
              if (e.key != 'partner' || widget.firms.isNotEmpty)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() => _kind = v ?? _kind),
        ),
        if (_kind == 'partner') ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _firm,
            decoration: const InputDecoration(labelText: 'Which firm'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Not about one firm')),
              for (final f in widget.firms)
                DropdownMenuItem(value: f.partnerId, child: Text(f.partnerName)),
            ],
            onChanged: (v) => setState(() => _firm = v),
          ),
        ],
        if (_kind == 'grievance') ...[
          const SizedBox(height: 10),
          const Text(
            'A formal grievance goes to our Grievance Officer, '
            '$grievanceOfficerName. $grievanceResponseNote',
            style: TextStyle(color: TijoriTheme.muted),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _subject,
          maxLength: 120,
          decoration: const InputDecoration(labelText: 'Subject'),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          controller: _body,
          maxLength: 5000,
          minLines: 5,
          maxLines: 12,
          decoration: const InputDecoration(
              labelText: 'Your message', alignLabelWithHint: true),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _ready && !_sending ? _send : null,
          child: Text(_sending ? 'Sending…' : 'Send'),
        ),
      ]),
    );
  }
}

class SupportThreadScreen extends StatefulWidget {
  const SupportThreadScreen({super.key, required this.threadId});
  final String threadId;

  @override
  State<SupportThreadScreen> createState() => _SupportThreadScreenState();
}

class _SupportThreadScreenState extends State<SupportThreadScreen> {
  SupportThread? _thread;
  final _reply = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final t = await context.read<AppState>().loadSupportThread(widget.threadId);
    if (mounted) setState(() => _thread = t);
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final t = await context
          .read<AppState>()
          .replySupportThread(widget.threadId, _reply.text.trim());
      _reply.clear();
      if (mounted) setState(() => _thread = t);
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(_errorText(e, 'Could not send. Try again.'))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _thread;
    return Scaffold(
      appBar: AppBar(title: Text(t?.reference ?? 'Message')),
      body: t == null
          ? const Center(child: CircularProgressIndicator())
          : _page([
              Text(t.subject,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                [
                  t.kindLabel,
                  if (t.partnerName != null) 'About ${t.partnerName}',
                  supportStatusLabel(t.status),
                ].join(' · '),
                style: const TextStyle(color: TijoriTheme.muted),
              ),
              const SizedBox(height: 14),
              for (final m in t.messages)
                Align(
                  alignment: m.fromTijori
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    constraints: const BoxConstraints(maxWidth: 560),
                    decoration: BoxDecoration(
                      color: m.fromTijori
                          ? const Color(0xFFEEF1FF)
                          : const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.fromTijori ? 'Tijori' : 'You',
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 12)),
                        const SizedBox(height: 4),
                        SelectableText(m.body),
                        const SizedBox(height: 4),
                        Text(_date(m.at),
                            style: const TextStyle(
                                color: TijoriTheme.muted, fontSize: 11)),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              if (!t.isOpen)
                const Text(
                    'This conversation is closed. Start a new message if you '
                    'need more help.',
                    style: TextStyle(color: TijoriTheme.muted))
              else ...[
                const _Warning(supportReadableWarning),
                const SizedBox(height: 8),
                TextField(
                  controller: _reply,
                  maxLength: 5000,
                  minLines: 2,
                  maxLines: 8,
                  decoration: const InputDecoration(labelText: 'Reply'),
                  onChanged: (_) => setState(() {}),
                ),
                FilledButton(
                  onPressed: _reply.text.trim().isEmpty || _sending ? null : _send,
                  child: Text(_sending ? 'Sending…' : 'Send reply'),
                ),
              ],
            ]),
    );
  }
}

// =============================================================================
// Your rights
// =============================================================================

class YourRightsScreen extends StatefulWidget {
  const YourRightsScreen({super.key});

  @override
  State<YourRightsScreen> createState() => _YourRightsScreenState();
}

class _YourRightsScreenState extends State<YourRightsScreen> {
  List<RightsRequest>? _requests;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<AppState>().loadRightsRequests();
      if (mounted) setState(() => _requests = r);
    } catch (_) {
      if (mounted) setState(() => _requests = const []);
    }
  }

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  Future<void> _request(String right) async {
    final sent = await Navigator.of(context).push<RightsRequest>(
        MaterialPageRoute(builder: (_) => RightsRequestScreen(right: right)));
    if (sent != null) await _load();
  }

  Widget _right({
    required String right,
    required IconData icon,
    required String doNow,
    String? actionLabel,
    VoidCallback? action,
  }) =>
      Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(icon, color: TijoriTheme.accent),
                const SizedBox(width: 10),
                Text(rightsLabels[right]!,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 6),
              Text(doNow, style: const TextStyle(color: TijoriTheme.muted)),
              Wrap(
                spacing: 8,
                children: [
                  if (action != null)
                    FilledButton.tonal(
                        onPressed: action, child: Text(actionLabel!)),
                  TextButton(
                    key: ValueKey('rights-request-$right'),
                    onPressed: () => _request(right),
                    child: const Text('Send a request'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final requests = _requests;
    return Scaffold(
      appBar: AppBar(title: const Text('Your rights')),
      body: _page([
        const Text(
          'You can use these rights with Tijori at any time. Most can be done '
          'straight away in the app; for anything else, send a request and '
          "we'll answer within one month.",
          style: TextStyle(color: TijoriTheme.muted, height: 1.4),
        ),
        const SizedBox(height: 14),
        _right(
          right: 'access',
          icon: Icons.download_outlined,
          doNow: 'Download your records and documents now, as a file on '
              'this device.',
          actionLabel: 'Download my data',
          action: () => _open(const DownloadDataScreen()),
        ),
        _right(
          right: 'correction',
          icon: Icons.edit_outlined,
          doNow: 'Edit any record from its page. For anything you can’t '
              'change yourself, send a request.',
        ),
        _right(
          right: 'erasure',
          icon: Icons.delete_outline,
          doNow: 'Delete records yourself, or delete your whole account.',
          actionLabel: 'Delete account',
          action: () => _open(const DeleteAccountScreen()),
        ),
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading:
                const Icon(Icons.fact_check_outlined, color: TijoriTheme.accent),
            title: const Text('Withdraw consent',
                style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text(
                'Change your choices in Your consents, or disconnect a firm '
                'in Partners. It takes effect at once.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(const YourConsentsScreen()),
          ),
        ),
        _right(
          right: 'nomination',
          icon: Icons.person_add_alt_outlined,
          doNow: 'Name someone who may use these rights for you if you die or '
              "can't act yourself. Send their name and how to contact them; "
              'we confirm it with you.',
        ),
        const SizedBox(height: 10),
        const Text('Requests to a firm',
            style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        const Text(
          'For data a firm received from you, contact the firm using its '
          'grievance contact in Partners → Contacts & Grievance.',
          style: TextStyle(color: TijoriTheme.muted),
        ),
        const SizedBox(height: 18),
        const Text('Your requests',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (requests == null)
          const Center(child: CircularProgressIndicator())
        else if (requests.isEmpty)
          const Text('None yet.', style: TextStyle(color: TijoriTheme.muted))
        else
          for (final r in requests)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ExpansionTile(
                title: Text(r.rightLabel),
                subtitle: Text(
                    '${r.reference} · ${_date(r.createdAt)} · ${supportStatusLabel(r.status)}'),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(r.details),
                  if (r.response.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Text('Our response',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    SelectableText(r.response),
                  ],
                ],
              ),
            ),
      ]),
    );
  }
}

class RightsRequestScreen extends StatefulWidget {
  const RightsRequestScreen({super.key, required this.right});
  final String right;

  @override
  State<RightsRequestScreen> createState() => _RightsRequestScreenState();
}

class _RightsRequestScreenState extends State<RightsRequestScreen> {
  final _details = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await context
          .read<AppState>()
          .sendRightsRequest(widget.right, _details.text.trim());
      messenger.showSnackBar(
          SnackBar(content: Text('Sent. Your reference is ${r.reference}.')));
      if (mounted) Navigator.of(context).pop(r);
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(_errorText(e, 'Could not send. Try again.'))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(rightsLabels[widget.right]!)),
      body: _page([
        const _Warning(supportReadableWarning),
        const SizedBox(height: 12),
        const Text(
          'Tell us what you need. We confirm it is you before acting, and '
          'answer within one month.',
          style: TextStyle(color: TijoriTheme.muted),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _details,
          maxLength: 5000,
          minLines: 5,
          maxLines: 12,
          decoration: const InputDecoration(
              labelText: 'Your request', alignLabelWithHint: true),
          onChanged: (_) => setState(() {}),
        ),
        FilledButton(
          onPressed:
              _details.text.trim().isEmpty || _sending ? null : _send,
          child: Text(_sending ? 'Sending…' : 'Send request'),
        ),
      ]),
    );
  }
}
