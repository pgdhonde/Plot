import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/platform.dart';
import '../core/stream_cipher.dart';
import '../models/attachment_models.dart';
import '../models/inbox_models.dart';
import '../models/partner_models.dart';
import '../models/support_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/attachment_view.dart';
import '../widgets/shared_files.dart';
import '../widgets/tijori_id_panel.dart';
import '../widgets/tijori_ui.dart';
import '../widgets/voice_note.dart';
import 'partner_request_review_screen.dart';
import 'partner_share_screen.dart';
import 'support_screens.dart';
import 'your_consents_screen.dart';

/// Partners (ADR-017 slice 1): firms (CA, MFD, insurance planner…) that ask
/// to connect and send documents. Nothing a partner sends goes into the
/// vault until the user approves it; undecided items are erased after 30
/// days. Behind `partnerPortalEnabled`.
class PartnersScreen extends StatefulWidget {
  const PartnersScreen({super.key, this.initialTab = 0});

  /// 0 Overview, 1 Received documents, 2 Requests, 3 Shared,
  /// 4 Connections, 5 Privacy & Consent, 6 Your rights,
  /// 7 Contacts & Grievance.
  final int initialTab;

  @override
  State<PartnersScreen> createState() => _PartnersScreenState();
}

class _PartnersScreenState extends State<PartnersScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 8,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 7),
  );
  bool _loading = true;
  String? _error;
  TijoriIdInfo _tijoriId = const TijoriIdInfo();
  List<InboxItem> _received = [];
  List<PartnerConnection> _connections = [];
  String? _busyId;
  // ADR-017 slice 2
  List<DeliveryHistoryItem> _history = [];
  List<(String, String, DateTime)> _consents = [];
  bool _support = false;
  List<SupportThread> _threads = [];
  // ADR-017 slice 3
  List<PartnerRequestInfo> _requests = [];
  List<PartnerShareInfo> _shares = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    try {
      final results = await Future.wait([
        state.loadTijoriId(),
        state.loadInbox(),
        state.loadPartnerConnections(),
      ]);
      if (!mounted) return;
      setState(() {
        _tijoriId = results[0] as TijoriIdInfo;
        _received = results[1] as List<InboxItem>;
        _connections = results[2] as List<PartnerConnection>;
        _error = null;
      });
      // Slice 2 extras: the screen still works if any of these fail.
      final history = await _orNull(state.loadDeliveryHistory);
      final consents = await _orNull(state.loadPartnerConsentHistory);
      final support = await _orNull(state.checkSupportAvailable) ?? false;
      final threads = support ? await _orNull(state.loadSupportThreads) : null;
      final requests = await _orNull(state.loadPartnerRequests);
      final shares = await _orNull(state.loadPartnerShares);
      if (!mounted) return;
      setState(() {
        _requests = requests ?? const [];
        _shares = shares ?? const [];
        _history = history ?? const [];
        _consents = consents ?? const [];
        _support = support;
        _threads = threads ?? const [];
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load your partners.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static Future<T?> _orNull<T>(Future<T> Function() load) async {
    try {
      return await load();
    } catch (_) {
      return null;
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  List<PartnerConnection> get _pending =>
      _connections.where((c) => c.isPending).toList();
  List<PartnerConnection> get _active =>
      _connections.where((c) => c.isActive).toList();
  List<PartnerRequestInfo> get _openRequests =>
      _requests.where((r) => r.isOpen).toList();

  // ------------------------------------------------------------ connections

  /// Report a firm to Tijori, optionally blocking it too (ADR-017 slice 2).
  Future<void> _report(String partnerId, String partnerName,
      {bool canBlock = true}) async {
    final answer = await showDialog<(String, String, bool)>(
      context: context,
      builder: (_) =>
          _ReportDialog(partnerName: partnerName, canBlock: canBlock),
    );
    if (answer == null || !mounted) return;
    final (reason, note, block) = answer;
    try {
      await context
          .read<AppState>()
          .reportPartner(partnerId, reason: reason, note: note, block: block);
      _toast(block
          ? 'Reported, and $partnerName is blocked'
          : 'Reported. Thank you, our team will look at it.');
      await _load();
    } catch (_) {
      _toast('Could not send the report. Try again.');
    }
  }

  Future<void> _decide(PartnerConnection c, String action) async {
    if (action == 'report') {
      return _report(c.partnerId, c.partnerName,
          canBlock: c.status != 'blocked');
    }
    if (action == 'share') return _openShare(c);
    if (action == 'accept' && !await _confirmConnect(c)) return;
    if (action == 'block' &&
        !await _confirm(
          'Block ${c.partnerName}?',
          "They won't be able to send you anything or ask to connect again. "
              'Anything they sent that is still waiting is deleted.',
          'Block',
        )) {
      return;
    }
    if (action == 'disconnect' &&
        !await _confirm(
          'Disconnect ${c.partnerName}?',
          'They will no longer be connected with you. Anything they sent that '
              'is still waiting is deleted. Documents you already approved '
              'stay in your vault.',
          'Disconnect',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busyId = c.id);
    try {
      await context.read<AppState>().decidePartnerConnection(c.id, action);
      _toast(switch (action) {
        'accept' => 'Connected with ${c.partnerName}',
        'decline' => 'Declined',
        'block' => '${c.partnerName} is blocked',
        _ => 'Disconnected',
      });
      await _load();
    } catch (_) {
      _toast('Could not save your answer. Try again.');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<bool> _confirmConnect(PartnerConnection c) async {
    final state = context.read<AppState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Connect with ${c.partnerName}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(c.kindLabel, style: const TextStyle(color: TijoriTheme.muted)),
            if (c.viaPortal) throughPortal(c.via),
            const SizedBox(height: 12),
            const Text('They may send documents for:',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final cat in c.categories)
                  Chip(
                    label: Text(state.categoryName(cat)),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            // Recorded with the answer (ADR-015): keep exactly as written.
            const Text(partnerConnectNotice),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Connect')),
        ],
      ),
    );
    return ok == true;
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

  // --------------------------------------------------------------- received

  Future<void> _approve(InboxItem item) async {
    final state = context.read<AppState>();
    final forPerson = await _orNull(() => state.openDeliveryForPerson(item));
    if (!mounted) return;
    final choice = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          _ApproveSheet(item: item, state: state, forPerson: forPerson),
    );
    if (choice == null || !mounted) return;
    final (familyId, categoryId) = choice;
    setState(() => _busyId = item.id);
    try {
      await state.acceptDelivery(item,
          categoryId: categoryId, familyId: familyId);
      if (!mounted) return;
      setState(
          () => _received = _received.where((i) => i.id != item.id).toList());
      _toast('Saved to ${state.categoryName(categoryId)}');
    } on DeliveryNoRoom catch (e) {
      _toast(e.message);
    } on StreamFilesUnavailable {
      _toast("This document has a file over 10 MB, which can't be saved "
          "here yet. It's still waiting here.");
    } catch (_) {
      _toast("Couldn't save it. It's still waiting here; try again.");
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _reject(InboxItem item) async {
    if (!await _confirm(
      'Reject this document?',
      "It is deleted and won't be saved to your vault. "
          '${item.partnerName} can send it again if needed.',
      'Reject',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busyId = item.id);
    try {
      await context.read<AppState>().rejectDelivery(item.id);
      if (!mounted) return;
      setState(
          () => _received = _received.where((i) => i.id != item.id).toList());
      _toast('Rejected');
    } catch (_) {
      _toast('Could not reject. Try again.');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Partners'),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: [
            const Tab(text: 'Overview'),
            Tab(text: 'Received documents${_badge(_received.length)}'),
            Tab(text: 'Requests${_badge(_openRequests.length)}'),
            const Tab(text: 'Shared'),
            Tab(text: 'Connections${_badge(_pending.length)}'),
            const Tab(text: 'Privacy & Consent'),
            const Tab(text: 'Your rights'),
            Tab(text: 'Contacts & Grievance${_badge(_replies)}'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(message: _error!, onRetry: _load)
              : TabBarView(
                  controller: _tabs,
                  children: [
                    _tabList(_overview()),
                    _tabList(_receivedTab()),
                    _tabList(_requestsTab()),
                    _tabList(_sharedTab()),
                    _tabList(_connectionsTab()),
                    _tabList(_privacyTab()),
                    _tabList(_rightsTab()),
                    _tabList(_contactsTab()),
                  ],
                ),
    );
  }

  static String _badge(int n) => n == 0 ? '' : ' ($n)';

  /// Messages to Tijori with an answer the customer hasn't replied to.
  int get _replies => _threads.where((t) => t.hasReply).length;

  void _push(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  Future<void> _openMessages() async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MessagesToTijoriScreen(firms: _knownFirms)));
    await _load();
  }

  /// Firms the customer has dealt with (connected, asked, or sent something).
  List<PartnerConnection> get _knownFirms => _connections;

  /// The last 10 things that happened, newest first.
  List<(DateTime, String)> get _activity {
    final out = <(DateTime, String)>[
      for (final c in _connections)
        (c.decidedAt ?? c.requestedAt,
            c.decidedAt == null
                ? '${c.partnerName} asked to connect'
                : '${c.partnerName}: ${c.statusLabel.toLowerCase()}'),
      for (final d in _received)
        (d.createdAt, '${d.partnerName} sent ${d.title.isEmpty ? 'a document' : d.title}'),
      for (final h in _history)
        (h.decidedAt ?? h.createdAt,
            '${h.title.isEmpty ? 'A document' : h.title} from ${h.partnerName}: '
                '${h.statusLabel.toLowerCase()}'),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return out.take(10).toList();
  }

  static String _day(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]} ${l.year}';
  }

  Widget _tabList(List<Widget> children) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 40),
          children: [
            ContentWidth(
              max: 900,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ],
        ),
      );

  List<Widget> _overview() {
    final tabs = _tabs;
    return [
      const Text(
        'Your choice matters. Partners can send you documents, but nothing '
        'goes into your vault until you approve it, and they never see what '
        "is in your vault. Anything you don't decide on within 30 days is "
        'deleted.',
        style: TextStyle(color: TijoriTheme.muted, height: 1.4),
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _CountCard(
            label: 'Waiting for your approval',
            count: _received.length,
            action: 'Review documents',
            onTap: () => tabs.animateTo(1),
          ),
          _CountCard(
            label: 'Asking for documents',
            count: _openRequests.length,
            action: 'Answer requests',
            onTap: () => tabs.animateTo(2),
          ),
          _CountCard(
            label: 'Asking to connect',
            count: _pending.length,
            action: 'Review requests',
            onTap: () => tabs.animateTo(4),
          ),
          _CountCard(
            label: 'Connected partners',
            count: _active.length,
            action: 'Manage',
            onTap: () => tabs.animateTo(4),
          ),
          if (_support)
            _CountCard(
              label: 'Open messages to Tijori',
              count: _threads.where((t) => t.isOpen).length,
              action: 'Contacts & Grievance',
              onTap: () => tabs.animateTo(7),
            ),
        ],
      ),
      if (_activity.isNotEmpty) ...[
        const SizedBox(height: 20),
        const _SectionTitle('Recent activity'),
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            children: [
              for (final (at, what) in _activity)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(what),
                  trailing: Text(_day(at),
                      style: const TextStyle(color: TijoriTheme.muted)),
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 20),
      Surface(
        child: TijoriIdPanel(
          info: _tijoriId,
          onChanged: (info) {
            if (mounted) setState(() => _tijoriId = info);
          },
        ),
      ),
    ];
  }

  List<Widget> _receivedTab() {
    final state = context.read<AppState>();
    return [
      if (_received.isEmpty)
        const _EmptyCard(
          'Nothing waiting. Documents partners send you appear here for you '
          'to check before anything is saved.',
        )
      else
        for (final item in _received)
          _ReceivedCard(
            item: item,
            busy: _busyId == item.id,
            onApprove: () => _approve(item),
            onReject: () => _reject(item),
            onReport: () => _report(item.partnerId, item.partnerName),
          ),
      const SizedBox(height: 24),
      const _SectionTitle('History'),
      const Text(
        'What you decided in the last 12 months. The documents themselves '
        "aren't kept here: saved ones are in your vault, the rest were "
        'deleted.',
        style: TextStyle(color: TijoriTheme.muted),
      ),
      const SizedBox(height: 10),
      if (_history.isEmpty)
        const _EmptyCard('Nothing yet.')
      else
        Surface(
          key: const ValueKey('delivery-history'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            children: [
              for (final h in _history)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(h.title.isEmpty
                      ? state.categoryName(h.category)
                      : h.title),
                  subtitle: Text([
                    'From ${h.partnerName}',
                    if (h.sentBy.isNotEmpty) 'sent by ${h.sentBy}',
                    if (h.files > 0) '${h.files} file${h.files == 1 ? '' : 's'}',
                    _day(h.createdAt),
                  ].join(' · ')),
                  trailing: Text(h.statusLabel,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
            ],
          ),
        ),
    ];
  }

  // ------------------------------------------------------ privacy & consent

  List<Widget> _privacyTab() => [
        const Text(
          'Each time you accept, decline, block or disconnect a partner, '
          'Tijori records your choice and the notice you saw.',
          style: TextStyle(color: TijoriTheme.muted, height: 1.4),
        ),
        const SizedBox(height: 12),
        const Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('The notice you agree to when connecting',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              SizedBox(height: 6),
              Text(partnerConnectNotice),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const _SectionTitle('Your partner decisions'),
        if (_consents.isEmpty)
          const _EmptyCard('No decisions yet.')
        else
          Surface(
            key: const ValueKey('partner-consents'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                for (final (connectionId, action, at) in _consents)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_connectionName(connectionId)),
                    subtitle: Text(_day(at)),
                    trailing: Text(switch (action) {
                      'granted' => 'Accepted',
                      'refused' => 'Declined or blocked',
                      'withdrawn' => 'Disconnected or blocked',
                      _ => action,
                    }),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.fact_check_outlined,
                color: TijoriTheme.accent),
            title: const Text('Your consents'),
            subtitle: const Text(
                'Everything you agreed to, and email offers on or off'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _push(const YourConsentsScreen()),
          ),
        ),
      ];

  String _connectionName(String connectionId) =>
      _connections.where((c) => c.id == connectionId).firstOrNull?.partnerName ??
      'A partner';

  // ------------------------------------------------------------ your rights

  List<Widget> _rightsTab() => [
        const Text(
          'Your rights over your data: access, correction, erasure, '
          'withdrawing consent and nominating someone.',
          style: TextStyle(color: TijoriTheme.muted, height: 1.4),
        ),
        const SizedBox(height: 12),
        if (_support)
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.gavel_outlined,
                  color: TijoriTheme.accent),
              title: const Text('Your rights with Tijori'),
              subtitle: const Text(
                  'Do it now in the app, or send a request'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _push(const YourRightsScreen()),
            ),
          )
        else
          const _EmptyCard(
            'To use a right with Tijori, write to our Grievance Officer at '
            '$grievanceOfficerEmail.',
          ),
        const SizedBox(height: 16),
        const _SectionTitle('Rights with a firm'),
        const Text(
          'For data a firm received from you, contact the firm directly. '
          'Its privacy and grievance contacts are in Contacts & Grievance.',
          style: TextStyle(color: TijoriTheme.muted),
        ),
      ];

  // --------------------------------------------------- contacts & grievance

  List<Widget> _contactsTab() {
    final firms = _connections
        .where((c) => c.contacts.isNotEmpty || c.isActive)
        .toList();
    return [
      const _SectionTitle('Tijori'),
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Grievance Officer',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const SelectableText(
                '$grievanceOfficerName · $grievanceOfficerEmail'),
            const SizedBox(height: 4),
            const Text(grievanceResponseNote,
                style: TextStyle(color: TijoriTheme.muted)),
            if (_support) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                key: const ValueKey('open-messages'),
                onPressed: _openMessages,
                icon: const Icon(Icons.mail_outline),
                label: Text('Messages to Tijori${_badge(_replies)}'),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 20),
      const _SectionTitle('Firms'),
      const Text('Details given by the firm. Tijori has not checked them.',
          style: TextStyle(color: TijoriTheme.muted)),
      const SizedBox(height: 10),
      if (firms.isEmpty)
        const _EmptyCard('No firms yet.')
      else
        for (final c in firms)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.partnerName,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  Text('${c.kindLabel} · ${c.statusLabel}',
                      style: const TextStyle(color: TijoriTheme.muted)),
                  const SizedBox(height: 6),
                  if (c.contacts.isEmpty)
                    const Text('This firm has not given contact details yet.',
                        style: TextStyle(color: TijoriTheme.muted))
                  else
                    for (final e in c.contacts.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: SelectableText.rich(TextSpan(children: [
                          TextSpan(
                              text:
                                  '${PartnerConnection.contactLabels[e.key] ?? e.key}: ',
                              style:
                                  const TextStyle(color: TijoriTheme.muted)),
                          TextSpan(text: e.value),
                        ])),
                      ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(spacing: 8, children: [
                      if (_support)
                        TextButton(
                          onPressed: () async {
                            await Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => NewSupportMessageScreen(
                                    firms: _knownFirms,
                                    kind: 'partner',
                                    firmId: c.partnerId)));
                            await _load();
                          },
                          child: const Text('Tell Tijori about a problem'),
                        ),
                      TextButton(
                        onPressed: () => _report(c.partnerId, c.partnerName,
                            canBlock: c.status != 'blocked'),
                        child: const Text('Report'),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ),
    ];
  }

  // ------------------------------------------- sharing and requests (slice 3)

  Future<void> _openShare(PartnerConnection c,
      {PartnerRequestInfo? request, PartnerRequestItem? item}) async {
    final shared = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PartnerShareScreen(
        partnerId: c.partnerId,
        partnerName: c.partnerName,
        categories: c.categories,
        request: request,
        item: item,
        connection: c,
      ),
    ));
    if (shared == true) {
      _toast('Shared with ${c.partnerName}');
      await _load();
    }
  }

  Future<void> _reviewRequest(
      PartnerRequestInfo r, PartnerRequestItem item) async {
    final c = _active.where((c) => c.partnerId == r.partnerId).firstOrNull;
    if (c == null) {
      _toast('You are no longer connected with ${r.partnerName}.');
      return;
    }
    final answered = await showPartnerRequestReview(context,
        request: r, item: item, categories: c.categories, connection: c);
    if (answered) {
      _toast('Your response was sent to ${r.partnerName}');
      await _load();
    }
  }

  Future<void> _declineItems(PartnerRequestInfo r,
      {PartnerRequestItem? item}) async {
    if (!await _confirm(
      item == null ? 'Decline this request?' : 'Decline "${item.name}"?',
      '${r.partnerName} is told you declined. Nothing is shared.',
      'Decline',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busyId = r.id);
    try {
      await context.read<AppState>().declinePartnerRequest(r.id,
          itemIds: item == null ? const [] : [item.id]);
      _toast('Declined');
      await _load();
    } catch (_) {
      _toast('Could not save your answer. Try again.');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _revokeShare(PartnerShareInfo s) async {
    if (!await _confirm(
      'Stop sharing with ${s.partnerName}?',
      'They can no longer open it in Tijori. Copies they already downloaded '
          "can't be deleted.",
      'Stop sharing',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busyId = s.id);
    try {
      await context.read<AppState>().revokePartnerShare(s.id);
      _toast('Stopped sharing');
      await _load();
    } catch (_) {
      _toast('Could not stop sharing. Try again.');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  List<Widget> _requestsTab() {
    final state = context.read<AppState>();
    final earlier = _requests.where((r) => !r.isOpen).toList();
    return [
      const Text(
        'Firms you are connected with can ask you for documents. You choose '
        'what to share, or decline. Nothing is shared until you review it.',
        style: TextStyle(color: TijoriTheme.muted, height: 1.4),
      ),
      const SizedBox(height: 12),
      if (_openRequests.isEmpty)
        const _EmptyCard('No requests waiting.')
      else
        for (final r in _openRequests)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Surface(
              key: ValueKey('partner-request-${r.id}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.partnerName,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  Text(
                    'For ${partnerPurposes[r.purpose] ?? r.purpose} · '
                    'by ${_day(r.dueDate)}',
                    style: const TextStyle(color: TijoriTheme.muted),
                  ),
                  if (r.forPerson != null) Text('For: ${r.forPerson}'),
                  if (r.reason != null) ...[
                    const SizedBox(height: 6),
                    Text(r.reason!),
                  ],
                  const SizedBox(height: 6),
                  for (final item in r.items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item.name),
                      subtitle: Text(state.categoryName(item.category)),
                      trailing: item.isOpen
                          ? FilledButton(
                              key: ValueKey(
                                  'partner-request-review-${r.id}-${item.id}'),
                              onPressed: _busyId == r.id
                                  ? null
                                  : () => _reviewRequest(r, item),
                              child: const Text('Review & respond'),
                            )
                          : Text(item.status == 'shared' ? 'Shared' : 'Declined',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(spacing: 8, children: [
                      TextButton(
                        onPressed: () => _report(r.partnerId, r.partnerName),
                        child: const Text('Report'),
                      ),
                      TextButton(
                        onPressed:
                            _busyId == r.id ? null : () => _declineItems(r),
                        child: const Text('Decline all'),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          ),
      if (earlier.isNotEmpty) ...[
        const SizedBox(height: 20),
        const _SectionTitle('Earlier'),
        Surface(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(children: [
            for (final r in earlier)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(r.partnerName),
                subtitle: Text(
                    '${r.items.length} item${r.items.length == 1 ? '' : 's'} · '
                    '${_day(r.createdAt)}'),
                trailing: Text(r.statusLabel),
              ),
          ]),
        ),
      ],
    ];
  }

  List<Widget> _sharedTab() {
    final state = context.read<AppState>();
    return [
      const Text(
        'What you shared with firms. Each one ends by itself when its time is '
        'up, or when you stop it. Tijori lists every time the firm opened it.',
        style: TextStyle(color: TijoriTheme.muted, height: 1.4),
      ),
      const SizedBox(height: 12),
      if (_active.isNotEmpty)
        for (final c in _active)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              onPressed: () => _openShare(c),
              icon: const Icon(Icons.ios_share),
              label: Text('Share with ${c.partnerName}'),
            ),
          ),
      if (_shares.isEmpty)
        const _EmptyCard('Nothing shared yet.')
      else
        for (final s in _shares)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Surface(
              key: ValueKey('partner-share-${s.id}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(s.partnerName,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                    Text(s.statusLabel,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                  Text([
                    state.categoryName(s.category),
                    if (s.fieldCount > 0)
                      '${s.fieldCount} detail${s.fieldCount == 1 ? '' : 's'}',
                    if (s.filesExpected > 0)
                      '${s.filesExpected} file${s.filesExpected == 1 ? '' : 's'}',
                    s.isActive
                        ? 'until ${_day(s.expiresAt)}'
                        : 'shared ${_day(s.createdAt)}',
                  ].join(' · '),
                      style: const TextStyle(color: TijoriTheme.muted)),
                  const SizedBox(height: 6),
                  if (s.accessLog.isEmpty)
                    const Text('Not opened yet.',
                        style: TextStyle(color: TijoriTheme.muted))
                  else
                    for (final (action, at) in s.accessLog.take(5))
                      Text(
                          '${action == 'opened' ? 'Opened' : 'Downloaded a file'} '
                          '· ${_day(at)}'),
                  if (s.isActive)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed:
                            _busyId == s.id ? null : () => _revokeShare(s),
                        child: const Text('Stop sharing'),
                      ),
                    ),
                ],
              ),
            ),
          ),
    ];
  }

  List<Widget> _connectionsTab() {
    final others =
        _connections.where((c) => !c.isPending && !c.isActive).toList();
    return [
      const _SectionTitle('Asking to connect'),
      if (_pending.isEmpty)
        const _EmptyCard('No one is asking to connect.')
      else
        for (final c in _pending)
          _ConnectionCard(
            connection: c,
            busy: _busyId == c.id,
            actions: const [
              ('Report', 'report', false),
              ('Block', 'block', false),
              ('Decline', 'decline', false),
              ('Accept', 'accept', true),
            ],
            onAction: (a) => _decide(c, a),
          ),
      const SizedBox(height: 20),
      const _SectionTitle('Connected'),
      if (_active.isEmpty)
        const _EmptyCard('No connected partners yet.')
      else
        for (final c in _active)
          _ConnectionCard(
            connection: c,
            busy: _busyId == c.id,
            actions: const [
              ('Report', 'report', false),
              ('Block', 'block', false),
              ('Disconnect', 'disconnect', false),
              ('Share documents', 'share', true),
            ],
            onAction: (a) => _decide(c, a),
          ),
      if (others.isNotEmpty) ...[
        const SizedBox(height: 20),
        const _SectionTitle('Earlier'),
        for (final c in others)
          _ConnectionCard(
            connection: c,
            busy: _busyId == c.id,
            actions: [
              ('Report', 'report', false),
              if (c.status != 'blocked') ('Block', 'block', false),
            ],
            onAction: (a) => _decide(c, a),
          ),
      ],
    ];
  }
}

// ---------------------------------------------------------------- widgets

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message),
            const SizedBox(height: 8),
            TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Surface(
        child: Text(text, style: const TextStyle(color: TijoriTheme.muted)),
      );
}

class _CountCard extends StatelessWidget {
  const _CountCard({
    required this.label,
    required this.count,
    required this.action,
    required this.onTap,
  });

  final String label;
  final int count;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 260,
        child: Surface(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$count',
                  style: const TextStyle(
                      fontSize: 28, fontWeight: FontWeight.w800)),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: onTap,
                child: Text('$action →'),
              ),
            ],
          ),
        ),
      );
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard({
    required this.connection,
    required this.busy,
    required this.actions,
    required this.onAction,
  });

  final PartnerConnection connection;
  final bool busy;

  /// (label, action, primary)
  final List<(String, String, bool)> actions;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final c = connection;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Surface(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(c.partnerName,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                Chip(
                  label: Text(c.statusLabel),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            Text(c.kindLabel, style: const TextStyle(color: TijoriTheme.muted)),
            if (c.viaPortal) throughPortal(c.via),
            if (c.renamedSinceConnected)
              Text('Was called ${c.previousName}',
                  key: const ValueKey('connection-renamed'),
                  style: const TextStyle(color: TijoriTheme.muted, fontSize: 13)),
            const SizedBox(height: 8),
            Text(
              'May send: ${c.categories.map(state.categoryName).join(', ')}',
              style: const TextStyle(fontSize: 13),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  for (final (label, action, primary) in actions)
                    primary
                        ? FilledButton(
                            onPressed: busy ? null : () => onAction(action),
                            child: Text(label))
                        : TextButton(
                            onPressed: busy ? null : () => onAction(action),
                            child: Text(label)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReceivedCard extends StatefulWidget {
  const _ReceivedCard({
    required this.item,
    required this.busy,
    required this.onApprove,
    required this.onReject,
    required this.onReport,
  });

  final InboxItem item;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onReport;

  @override
  State<_ReceivedCard> createState() => _ReceivedCardState();
}

class _ReceivedCardState extends State<_ReceivedCard> {
  Map<String, String>? _details;
  List<String>? _fileNames;
  String? _forPerson;
  bool _opening = false;

  Future<void> _preview() async {
    // Opened here, on this device, only when the user asks to look.
    setState(() => _opening = true);
    final state = context.read<AppState>();
    final item = widget.item;
    try {
      final details =
          await state.openDeliveryFields(item.fields, deliveryId: item.id);
      final names = [
        for (final f in item.files) await state.openDeliveryFileName(item, f),
      ];
      final forPerson = await state.openDeliveryForPerson(item);
      if (mounted) {
        setState(() {
          _details = details;
          _fileNames = names;
          _forPerson = forPerson;
        });
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _openFile(int index) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final item = widget.item;
    final file = item.files[index];
    final name = _fileNames?[index] ?? 'Document';
    try {
      // A large file sent in chunks (ADR-023 Addendum B) goes to a private
      // file on the phone chunk by chunk and opens only once every chunk
      // checked out; nothing is kept if one fails.
      if (file.isStream &&
          file.sizeBytes > attachmentMaxBytes &&
          !AppPlatform.isWeb &&
          !file.mimeType.startsWith('audio/') &&
          !file.mimeType.startsWith('image/')) {
        setState(() => _opening = true);
        try {
          final opened = await openStreamOutsideTijori(
            name: name,
            mimeType: file.mimeType,
            download: (sink) => state.downloadDeliveryStream(item, file, sink),
          );
          if (!opened) {
            messenger.showSnackBar(
                const SnackBar(content: Text('No app found to open this file')));
          }
        } finally {
          if (mounted) setState(() => _opening = false);
        }
        return;
      }
      final bytes = await state.downloadDeliveryFile(item, file);
      if (!mounted) return;
      if (file.mimeType.startsWith('audio/')) {
        await playVoiceNote(context, title: name, bytes: bytes);
        return;
      }
      // View only, inside Tijori, screenshots blocked (as shared files).
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => SharedFileViewer(
          item: AttachmentItem(
            id: file.id,
            recordId: item.id,
            name: name,
            kind: file.kind,
            mimeType: file.mimeType,
            sizeBytes: file.sizeBytes,
            createdAt: item.createdAt,
          ),
          bytes: bytes,
        ),
      ));
    } catch (_) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Could not open the file')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final item = widget.item;
    final days = item.daysLeft(DateTime.now());
    final soon = days <= 5;
    final details = _details;
    final names = _fileNames;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Surface(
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
              'From ${item.partnerName} · ${state.categoryName(item.category)}',
              style: const TextStyle(color: TijoriTheme.muted),
            ),
            if (item.sentBy.isNotEmpty)
              Text(
                'Sent by ${item.sentBy} (name given by the firm)',
                style: const TextStyle(color: TijoriTheme.muted, fontSize: 13),
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(item.connected
                      ? 'Connected partner'
                      : 'Not connected · sender not verified'),
                ),
                if (item.files.isNotEmpty)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                        '${item.files.length} file${item.files.length == 1 ? '' : 's'}'),
                  ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: soon ? const Color(0xFFFFF4DF) : null,
                  label: Text(days == 0
                      ? 'Deleted today if not approved'
                      : 'Deleted in $days day${days == 1 ? '' : 's'} if not approved'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (details == null)
              TextButton.icon(
                onPressed: _opening ? null : _preview,
                icon: const Icon(Icons.lock_open_outlined),
                label: Text(_opening ? 'Opening…' : 'Preview'),
              )
            else ...[
              if (_forPerson != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text.rich(TextSpan(children: [
                    const TextSpan(
                        text: 'For: ',
                        style: TextStyle(color: TijoriTheme.muted)),
                    TextSpan(
                        text: _forPerson,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ])),
                ),
              for (final e in details.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(
                        text: '${e.key}: ',
                        style: const TextStyle(color: TijoriTheme.muted)),
                    TextSpan(text: e.value),
                  ])),
                ),
              for (var i = 0; i < item.files.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(item.files[i].mimeType.startsWith('image/')
                      ? Icons.image_outlined
                      : item.files[i].mimeType.startsWith('audio/')
                          ? Icons.mic_none
                          : Icons.picture_as_pdf_outlined),
                  title: Text(names?[i] ?? 'Document'),
                  subtitle: Text(item.files[i].sizeLabel),
                  trailing: const Icon(Icons.visibility_outlined),
                  onTap: () => _openFile(i),
                ),
            ],
            const SizedBox(height: 8),
            // Wraps onto two lines on narrow phones.
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 4,
              children: [
                TextButton(
                  onPressed: widget.busy ? null : widget.onReport,
                  child: const Text('Report'),
                ),
                TextButton(
                  onPressed: widget.busy ? null : widget.onReject,
                  child: const Text('Reject'),
                ),
                FilledButton(
                  onPressed: widget.busy ? null : widget.onApprove,
                  child: Text(widget.busy ? 'Saving…' : 'Approve'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Report a firm: a reason, an optional note, and Block in the same step.
/// Returns (reason, note, block).
class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.partnerName, required this.canBlock});
  final String partnerName;
  final bool canBlock;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  String? _reason;
  bool _block = false;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('report-dialog'),
      title: Text('Report ${widget.partnerName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("Tijori's team reviews reports and can suspend a firm."),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: _reason,
              onChanged: (v) => setState(() => _reason = v),
              child: Column(
                children: [
                  for (final e in partnerReportReasons.entries)
                    RadioListTile<String>(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: e.key,
                      title: Text(e.value),
                    ),
                ],
              ),
            ),
            TextField(
              controller: _note,
              maxLength: 1000,
              maxLines: 3,
              decoration: const InputDecoration(
                  labelText: 'What happened (optional)',
                  helperText: supportReadableWarning,
                  helperMaxLines: 3),
            ),
            if (widget.canBlock) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _block,
                onChanged: (v) => setState(() => _block = v ?? false),
                title: Text('Also block ${widget.partnerName}'),
                subtitle: const Text(
                    "They can't send you anything or ask to connect again. "
                    'Anything they sent that is still waiting is deleted.'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: _reason == null
              ? null
              : () => Navigator.pop(
                  context, (_reason!, _note.text.trim(), _block)),
          child: Text(_block ? 'Report and block' : 'Report'),
        ),
      ],
    );
  }
}

/// Where to save an approved document: one of the user's own families, and
/// a category this partner may send to. Returns (family id, category id).
class _ApproveSheet extends StatefulWidget {
  const _ApproveSheet(
      {required this.item, required this.state, this.forPerson});
  final InboxItem item;
  final AppState state;

  /// Who the firm says it is for (opened on this device), if it said.
  final String? forPerson;

  @override
  State<_ApproveSheet> createState() => _ApproveSheetState();
}

class _ApproveSheetState extends State<_ApproveSheet> {
  late String? _family;
  late String _category;

  @override
  void initState() {
    super.initState();
    final own = widget.state.families.where((f) => !f.isGuest).toList();
    final active = widget.state.activeFamily;
    _family = active != null && !active.isGuest
        ? active.id
        : (own.isEmpty ? null : own.first.id);
    final allowed = widget.item.allowedCategories;
    _category = allowed.contains(widget.item.category)
        ? widget.item.category
        : allowed.first;
  }

  /// The family the named person belongs to: the active family when one of
  /// its people has that name (only the active family's people are loaded).
  String? get _personFamily {
    final name = widget.forPerson?.trim().toLowerCase();
    final active = widget.state.activeFamily;
    if (name == null || name.isEmpty || active == null || active.isGuest) {
      return null;
    }
    final match = widget.state.contacts
        .any((c) => c.name.trim().toLowerCase() == name);
    return match ? active.id : null;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final own = state.families.where((f) => !f.isGuest).toList();
    final personFamily = _personFamily;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Save to your vault',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            'It becomes a normal record, encrypted again with your own key. '
            '${widget.item.partnerName} gets no access to it.',
            style: const TextStyle(color: TijoriTheme.muted),
          ),
          if (widget.forPerson != null) ...[
            const SizedBox(height: 12),
            Text(
              personFamily == null
                  ? '${widget.item.partnerName} says this is for '
                      '${widget.forPerson}.'
                  : '${widget.item.partnerName} says this is for '
                      '${widget.forPerson}, who is in your '
                      '${state.activeFamily!.name} family.',
              key: const ValueKey('for-person-note'),
            ),
          ],
          const SizedBox(height: 16),
          if (own.isEmpty)
            const Text('Create a family first to save documents.')
          else
            DropdownButtonFormField<String>(
              initialValue: _family,
              decoration: const InputDecoration(labelText: 'Family'),
              items: [
                for (final f in own)
                  DropdownMenuItem(value: f.id, child: Text(f.name)),
              ],
              onChanged: (v) => setState(() => _family = v),
            ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              for (final c in widget.item.allowedCategories)
                DropdownMenuItem(value: c, child: Text(state.categoryName(c))),
            ],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _family == null
                ? null
                : () => Navigator.pop(context, (_family!, _category)),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
