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
import '../widgets/delivery_progress.dart';
import '../widgets/shared_files.dart';
import '../widgets/transfer_panel.dart';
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
      await saveDeliveryWithProgress(context, state, item,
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
          tabAlignment: TabAlignment.start,
          labelColor: TijoriTheme.accentInk,
          unselectedLabelColor: _Tone.subtle,
          indicatorColor: TijoriTheme.accent,
          indicatorWeight: 2.5,
          indicatorSize: TabBarIndicatorSize.tab,
          dividerColor: TijoriTheme.line,
          labelStyle:
              const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          unselectedLabelStyle:
              const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          tabs: [
            _tab('Overview'),
            _tab('Received', _received.length),
            _tab('Requests', _openRequests.length),
            _tab('Shared'),
            _tab('Connections', _pending.length),
            _tab('Privacy & Consent'),
            _tab('Your rights'),
            _tab('Contacts & Grievance', _replies),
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

  /// A tab label with the number waiting as a small round badge.
  static Widget _tab(String label, [int count = 0]) => Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            if (count > 0) ...[
              const SizedBox(width: 6),
              _CountBadge(count, key: ValueKey('tab-count-$label')),
            ],
          ],
        ),
      );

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
    final now = DateTime.now();
    final waiting = _received.length + _openRequests.length + _pending.length;
    final soonest = _received.isEmpty
        ? null
        : _received
            .map((i) => i.daysLeft(now))
            .reduce((a, b) => a < b ? a : b);
    final nextRequest = _openRequests.isEmpty
        ? null
        : (_openRequests.toList()
              ..sort((a, b) => a.dueDate.compareTo(b.dueDate)))
            .first;
    final openMessages = _threads.where((t) => t.isOpen).length;
    final activity = _activity;
    return [
      _SummaryCard(
        total: waiting,
        tiles: [
          (_received.length, 'To approve', () => tabs.animateTo(1)),
          (_openRequests.length,
              _openRequests.length == 1 ? 'Request' : 'Requests',
              () => tabs.animateTo(2)),
          (_pending.length, 'To connect', () => tabs.animateTo(4)),
        ],
      ),
      const SizedBox(height: 22),
      const _GroupLabel('Waiting on you'),
      _ListGroup(children: [
        _NavRow(
          leading: const _IconTile(Icons.description_outlined, _Tone.amber),
          title: 'Documents to approve',
          subtitle: soonest == null
              ? 'Nothing waiting'
              : soonest == 0
                  ? 'One is deleted today if not approved'
                  : '${_received.length == 1 ? 'It is' : 'Oldest is'} '
                      'deleted in $soonest day${soonest == 1 ? '' : 's'}',
          subtitleColor: soonest == null ? null : _Tone.amber.ink,
          count: _received.length,
          onTap: () => tabs.animateTo(1),
        ),
        _NavRow(
          leading: const _IconTile(Icons.assignment_outlined, _Tone.blue),
          title: 'Asking for documents',
          subtitle: nextRequest == null
              ? 'No requests'
              : '${nextRequest.partnerName} · due ${_day(nextRequest.dueDate)}',
          count: _openRequests.length,
          onTap: () => tabs.animateTo(2),
        ),
        _NavRow(
          leading: const _IconTile(Icons.link_rounded, _Tone.green),
          title: 'Asking to connect',
          subtitle: _pending.isEmpty
              ? 'No one is asking'
              : _pending.length == 1
                  ? '${_pending.first.partnerName} wants to connect'
                  : '${_pending.length} firms want to connect',
          count: _pending.length,
          onTap: () => tabs.animateTo(4),
        ),
        if (_support)
          _NavRow(
            leading:
                const _IconTile(Icons.support_agent_outlined, _Tone.grey),
            title: 'Messages to Tijori',
            subtitle: openMessages == 0
                ? 'No open messages'
                : '$openMessages open',
            count: _replies,
            onTap: () => tabs.animateTo(7),
          ),
      ]),
      if (_active.isNotEmpty) ...[
        const SizedBox(height: 22),
        const _GroupLabel('Your partners'),
        _ListGroup(children: [
          for (final c in _active)
            _NavRow(
              leading: _Monogram(c.partnerName),
              title: c.partnerName,
              subtitleWidget: _ConnectedLine(
                  shares: _shares
                      .where((s) => s.partnerId == c.partnerId && s.isActive)
                      .length),
              onTap: () => tabs.animateTo(4),
            ),
        ]),
      ],
      if (activity.isNotEmpty) ...[
        const SizedBox(height: 22),
        const _GroupLabel('Recent activity'),
        _ListGroup(children: [
          for (final (at, what) in activity)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(what,
                        style: const TextStyle(
                            fontSize: 14, color: TijoriTheme.ink, height: 1.3)),
                  ),
                  const SizedBox(width: 12),
                  Text(_day(at),
                      style: const TextStyle(
                          fontSize: 12.5, color: _Tone.subtle)),
                ],
              ),
            ),
        ]),
      ],
      const SizedBox(height: 22),
      Surface(
        radius: 18,
        child: TijoriIdPanel(
          info: _tijoriId,
          onChanged: (info) {
            if (mounted) setState(() => _tijoriId = info);
          },
        ),
      ),
      const SizedBox(height: 18),
      const _Note(
        Icons.lock_outline,
        'Partners never see what is in your vault. Nothing they send is saved '
        "until you approve it, and anything you don't decide on within 30 "
        'days is deleted.',
      ),
    ];
  }

  List<Widget> _receivedTab() {
    final state = context.read<AppState>();
    return [
      const _Banner(
        Icons.verified_user_outlined,
        "Nothing is added to your records until you approve. Documents you "
        "don't approve are deleted automatically.",
      ),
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
      const SizedBox(height: 12),
      const _GroupLabel('History'),
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Text(
          'What you decided in the last 12 months. The documents themselves '
          "aren't kept here: saved ones are in your vault, the rest were "
          'deleted.',
          style: TextStyle(color: _Tone.subtle, fontSize: 13, height: 1.4),
        ),
      ),
      if (_history.isEmpty)
        const _EmptyCard('Nothing yet.')
      else
        _ListGroup(
          key: const ValueKey('delivery-history'),
          children: [
            for (final h in _history)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    _Monogram(h.partnerName, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              h.title.isEmpty
                                  ? state.categoryName(h.category)
                                  : h.title,
                              style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: TijoriTheme.ink)),
                          const SizedBox(height: 2),
                          Text(
                              [
                                'From ${h.partnerName}',
                                if (h.sentBy.isNotEmpty) 'sent by ${h.sentBy}',
                                if (h.files > 0)
                                  '${h.files} file${h.files == 1 ? '' : 's'}',
                                _day(h.createdAt),
                              ].join(' · '),
                              style: const TextStyle(
                                  fontSize: 12.5, color: _Tone.subtle)),
                          const SizedBox(height: 6),
                          _Pill(h.statusLabel,
                              h.status == 'accepted'
                                  ? _Tone.green
                                  : _Tone.grey),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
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
      const _Banner(
        Icons.assignment_outlined,
        'Firms you are connected with can ask you for documents. You choose '
        'what to share, or decline. Nothing is shared until you review it.',
      ),
      if (_openRequests.isEmpty)
        const _EmptyCard('No requests waiting.')
      else
        for (final r in _openRequests) _requestCard(r, state),
      if (earlier.isNotEmpty) ...[
        const SizedBox(height: 10),
        const _GroupLabel('Earlier'),
        _ListGroup(children: [
          for (final r in earlier)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  _Monogram(r.partnerName, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.partnerName,
                            style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: TijoriTheme.ink)),
                        const SizedBox(height: 2),
                        Text(
                            '${r.items.length} item${r.items.length == 1 ? '' : 's'} · '
                            '${_day(r.createdAt)}',
                            style: const TextStyle(
                                fontSize: 12.5, color: _Tone.subtle)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _Pill(r.statusLabel,
                      r.status == 'answered' ? _Tone.green : _Tone.grey),
                ],
              ),
            ),
        ]),
      ],
    ];
  }

  Widget _requestCard(PartnerRequestInfo r, AppState state) {
    final days = _daysUntil(r.dueDate);
    final open = r.items.where((i) => i.isOpen).length;
    final busy = _busyId == r.id;
    return _Card(
      key: ValueKey('partner-request-${r.id}'),
      children: [
        _FirmHeader(
          name: r.partnerName,
          below: Text(partnerKindLabel(r.partnerKind),
              style: const TextStyle(fontSize: 12.5, color: _Tone.subtle)),
          trailing: _Pill(
            days < 0
                ? 'Past due'
                : days == 0
                    ? 'Due today'
                    : '$days day${days == 1 ? '' : 's'} left',
            days <= 5 ? _Tone.amber : _Tone.grey,
          ),
        ),
        if (r.via.isNotEmpty) throughPortal(r.via),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'Asking for ${r.items.length} document'
                '${r.items.length == 1 ? '' : 's'}',
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: TijoriTheme.ink)),
            const SizedBox(height: 3),
            Text('For ${partnerPurposes[r.purpose] ?? r.purpose}',
                style: const TextStyle(fontSize: 14, color: _Tone.subtle)),
          ],
        ),
        _Facts([
          if (r.forPerson != null)
            (
              'For',
              Text(r.forPerson!,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ('Due by', Text(_day(r.dueDate))),
        ]),
        if (r.reason != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: TijoriTheme.bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(r.reason!,
                style: const TextStyle(
                    fontSize: 13.5, height: 1.4, color: TijoriTheme.ink)),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _CapsLabel('Asked for'),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: _Tone.divider),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < r.items.length; i++) ...[
                    if (i > 0) const Divider(height: 1, color: _Tone.divider),
                    _requestItemRow(r, r.items[i], state, busy),
                  ],
                ],
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (open > 0)
              SizedBox(
                height: 46,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    shape: _buttonShape,
                    foregroundColor: TijoriTheme.ink,
                    side: const BorderSide(color: Color(0xFFD5DAE3)),
                  ),
                  onPressed: busy ? null : () => _declineItems(r),
                  child: Text(open == r.items.length
                      ? 'Decline all'
                      : 'Decline the rest'),
                ),
              ),
            _ReportLink(onPressed: () => _report(r.partnerId, r.partnerName)),
          ],
        ),
      ],
    );
  }

  Widget _requestItemRow(PartnerRequestInfo r, PartnerRequestItem item,
          AppState state, bool busy) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _IconTile(Icons.description_outlined, _Tone.blue, size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: TijoriTheme.ink)),
                  Text(state.categoryName(item.category),
                      style:
                          const TextStyle(fontSize: 12.5, color: _Tone.subtle)),
                  if (item.isOpen) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 38,
                      child: FilledButton(
                        key: ValueKey(
                            'partner-request-review-${r.id}-${item.id}'),
                        style: FilledButton.styleFrom(
                          shape: _buttonShape,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                        onPressed: busy ? null : () => _reviewRequest(r, item),
                        child: const Text('Review & respond',
                            style: TextStyle(fontSize: 13.5)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!item.isOpen) ...[
              const SizedBox(width: 8),
              _Pill(item.status == 'shared' ? 'Shared' : 'Declined',
                  item.status == 'shared' ? _Tone.green : _Tone.grey),
            ],
          ],
        ),
      );

  List<Widget> _sharedTab() {
    final state = context.read<AppState>();
    final active = _shares.where((s) => s.isActive).toList();
    final ended = _shares.where((s) => !s.isActive).toList();
    return [
      if (_active.isNotEmpty) ...[
        const _GroupLabel('Share with a partner'),
        LayoutBuilder(builder: (context, box) {
          final columns = box.maxWidth >= 560 ? 3 : 2;
          // Rows of equal-height tiles, however long a firm's name is.
          return Column(
            children: [
              for (var start = 0; start < _active.length; start += columns)
                Padding(
                  padding: EdgeInsets.only(top: start == 0 ? 0 : 10),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = start; i < start + columns; i++) ...[
                          if (i > start) const SizedBox(width: 10),
                          Expanded(
                            child: i < _active.length
                                ? _shareTile(_active[i])
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          );
        }),
        const SizedBox(height: 22),
      ],
      if (_shares.isEmpty)
        const _EmptyCard('Nothing shared yet.')
      else ...[
        if (active.isNotEmpty) ...[
          const _GroupLabel('Active shares'),
          for (final s in active) _shareCard(s, state),
        ],
        if (ended.isNotEmpty) ...[
          if (active.isNotEmpty) const SizedBox(height: 10),
          const _GroupLabel('Ended'),
          for (final s in ended) _shareCard(s, state),
        ],
      ],
      const SizedBox(height: 6),
      const _Note(
        Icons.lock_outline,
        'Each share ends by itself when its time is up, or when you stop it. '
        'Tijori lists every time the firm opened it.',
      ),
    ];
  }

  Widget _shareTile(PartnerConnection c) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: TijoriTheme.line),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openShare(c),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _Monogram(c.partnerName, size: 36),
                    Container(
                      width: 28,
                      height: 28,
                      decoration: const BoxDecoration(
                          color: TijoriTheme.softAccent,
                          shape: BoxShape.circle),
                      child: const Icon(Icons.add,
                          size: 18, color: TijoriTheme.accentInk),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text('Share with',
                    style: TextStyle(fontSize: 12, color: _Tone.subtle)),
                Text(c.partnerName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: TijoriTheme.ink)),
              ],
            ),
          ),
        ),
      );

  Widget _shareCard(PartnerShareInfo s, AppState state) {
    final what = [
      state.categoryName(s.category),
      if (s.fieldCount > 0)
        '${s.fieldCount} detail${s.fieldCount == 1 ? '' : 's'}',
      if (s.filesExpected > 0)
        '${s.filesExpected} file${s.filesExpected == 1 ? '' : 's'}',
    ].join(' · ');
    final days = _daysUntil(s.expiresAt);
    return _Card(
      key: ValueKey('partner-share-${s.id}'),
      children: [
        Row(
          children: [
            const _IconTile(Icons.folder_shared_outlined, _Tone.blue),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(what,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: TijoriTheme.ink)),
                  const SizedBox(height: 2),
                  Text('Shared with ${s.partnerName}',
                      style:
                          const TextStyle(fontSize: 12.5, color: _Tone.subtle)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _Pill(s.statusLabel, s.isActive ? _Tone.green : _Tone.grey,
                dot: s.isActive),
          ],
        ),
        _Strip(
          icon: Icons.event_outlined,
          tone: _Tone.grey,
          child: Row(
            children: [
              Expanded(
                child: Text(s.isActive
                    ? 'Until ${_day(s.expiresAt)}'
                    : 'Shared ${_day(s.createdAt)}'),
              ),
              if (s.isActive)
                Text(days <= 0
                    ? 'Ends today'
                    : '$days day${days == 1 ? '' : 's'} left'),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CapsLabel('What they did'),
            const SizedBox(height: 10),
            if (s.accessLog.isEmpty)
              const Text('Not opened yet.',
                  style: TextStyle(fontSize: 13.5, color: _Tone.subtle))
            else
              for (final (i, (action, at)) in s.accessLog.take(5).indexed)
                _LogEntry(
                  downloaded: action != 'opened',
                  at: _day(at),
                  last: i == s.accessLog.take(5).length - 1,
                ),
          ],
        ),
        if (s.isActive)
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                shape: _buttonShape,
                foregroundColor: _Tone.danger,
                side: const BorderSide(color: Color(0xFFF1C9C5)),
              ),
              onPressed: _busyId == s.id ? null : () => _revokeShare(s),
              icon: const Icon(Icons.block, size: 18),
              label: const Text('Stop sharing'),
            ),
          ),
      ],
    );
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

/// A pale fill with a darker ink of the same colour, for tiles and pills.
class _Tone {
  const _Tone(this.bg, this.ink);
  final Color bg;
  final Color ink;

  static const blue = _Tone(TijoriTheme.softAccent, TijoriTheme.accentInk);
  static const green = _Tone(Color(0xFFEAF1EC), Color(0xFF3F5E46));
  static const amber = _Tone(Color(0xFFFFF2E8), Color(0xFF8F4A15));
  static const grey = _Tone(Color(0xFFF1F3F7), Color(0xFF5F6878));

  /// Secondary text that still reads well on white.
  static const Color subtle = Color(0xFF5F6878);
  static const Color danger = Color(0xFFB3261E);
  static const Color divider = Color(0xFFEEF0F4);
}

class _CountBadge extends StatelessWidget {
  const _CountBadge(this.count, {super.key});
  final int count;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 20),
        height: 20,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: TijoriTheme.accent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text('$count',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w700)),
      );
}

/// The dark card at the top of Overview: how much is waiting, by kind.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.total, required this.tiles});
  final int total;

  /// (count, label, onTap)
  final List<(int, String, VoidCallback)> tiles;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('partners-summary'),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: TijoriTheme.brand,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(total == 0 ? 'ALL CAUGHT UP' : 'NEEDS YOUR ATTENTION',
                style: const TextStyle(
                    color: Color(0xFFB9C2E8),
                    fontSize: 11,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
                total == 0
                    ? 'Nothing waiting'
                    : '$total item${total == 1 ? '' : 's'}',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              total == 0
                  ? 'When a firm sends a document, asks for one or asks to '
                      'connect, it shows here.'
                  : 'Firms are waiting on you. Nothing reaches your vault '
                      'without your approval.',
              style: const TextStyle(
                  color: Color(0xFFD5DAEE), fontSize: 14, height: 1.4),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                for (var i = 0; i < tiles.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Material(
                      color: const Color(0xFF2B3550),
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: tiles[i].$3,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${tiles[i].$1}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700)),
                              Text(tiles[i].$2,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Color(0xFFD5DAEE),
                                      fontSize: 12.5)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
}

/// A small grey heading above a group.
class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(text,
            style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: _Tone.subtle,
                letterSpacing: 0.2)),
      );
}

/// White rounded box of rows with thin lines between them.
class _ListGroup extends StatelessWidget {
  const _ListGroup({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: TijoriTheme.line),
          borderRadius: BorderRadius.circular(16),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: _Tone.divider),
                children[i],
              ],
            ],
          ),
        ),
      );
}

/// A tappable row: picture, title, a line under it, a count and a chevron.
class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.leading,
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.subtitleColor,
    this.count = 0,
    this.onTap,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Color? subtitleColor;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: TijoriTheme.ink)),
                    const SizedBox(height: 2),
                    subtitleWidget ??
                        Text(subtitle ?? '',
                            style: TextStyle(
                                fontSize: 13,
                                color: subtitleColor ?? _Tone.subtle)),
                  ],
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 8),
                _CountBadge(count),
              ],
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, color: Color(0xFF9AA2B1)),
            ],
          ),
        ),
      );
}

class _IconTile extends StatelessWidget {
  const _IconTile(this.icon, this.tone, {this.size = 40});
  final IconData icon;
  final _Tone tone;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: tone.bg,
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Icon(icon, color: tone.ink, size: size * 0.5),
      );
}

/// A firm's initials in a coloured circle (no logos are loaded).
class _Monogram extends StatelessWidget {
  const _Monogram(this.name, {this.size = 40});
  final String name;
  final double size;

  static const _skip = {'and', '&', 'of', 'the', '-'};

  static String initials(String name) {
    final words = name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && !_skip.contains(w.toLowerCase()))
        .toList();
    if (words.isEmpty) return '?';
    return words.take(2).map((w) => w.characters.first.toUpperCase()).join();
  }

  static _Tone toneFor(String name) {
    const tones = [_Tone.blue, _Tone.green, _Tone.amber];
    return tones[name.codeUnits.fold(0, (a, b) => a + b) % tones.length];
  }

  @override
  Widget build(BuildContext context) {
    final tone = toneFor(name);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: tone.bg, shape: BoxShape.circle),
      child: Text(initials(name),
          style: TextStyle(
              color: tone.ink,
              fontSize: size * 0.34,
              fontWeight: FontWeight.w700)),
    );
  }
}

/// "● Connected · 1 active share" under a firm's name.
class _ConnectedLine extends StatelessWidget {
  const _ConnectedLine({this.shares = 0});
  final int shares;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: const BoxDecoration(
                color: TijoriTheme.live, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              shares == 0
                  ? 'Connected'
                  : 'Connected · $shares active share${shares == 1 ? '' : 's'}',
              style: TextStyle(fontSize: 13, color: _Tone.green.ink),
            ),
          ),
        ],
      );
}

/// A firm's initials and name at the top of a card, with a line under it.
class _FirmHeader extends StatelessWidget {
  const _FirmHeader({required this.name, required this.below, this.trailing});
  final String name;
  final Widget below;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          _Monogram(name),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: TijoriTheme.ink)),
                const SizedBox(height: 2),
                below,
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      );
}

/// Whether the sender is a connected firm, as a tick or a warning.
class _SenderCheck extends StatelessWidget {
  const _SenderCheck({required this.connected});
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final tone = connected ? _Tone.green : _Tone.amber;
    return Row(
      children: [
        Icon(connected ? Icons.check_rounded : Icons.warning_amber_rounded,
            size: 14, color: tone.ink),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            connected
                ? 'Connected partner'
                : 'Not connected · sender not verified',
            style: TextStyle(fontSize: 12.5, color: tone.ink),
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.tone, {this.dot = false});
  final String text;
  final _Tone tone;
  final bool dot;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: tone.bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dot) ...[
              Container(
                width: 6,
                height: 6,
                decoration:
                    BoxDecoration(color: tone.ink, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
            ],
            Text(text,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tone.ink)),
          ],
        ),
      );
}

/// A pale strip with an icon: a deadline, a date, a note.
class _Strip extends StatelessWidget {
  const _Strip({required this.icon, required this.child, required this.tone});
  final IconData icon;
  final Widget child;
  final _Tone tone;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: tone.bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, size: 17, color: tone.ink),
            const SizedBox(width: 8),
            Expanded(
              child: DefaultTextStyle.merge(
                style: TextStyle(fontSize: 13, color: tone.ink),
                child: child,
              ),
            ),
          ],
        ),
      );
}

/// The blue note at the top of a tab.
class _Banner extends StatelessWidget {
  const _Banner(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: TijoriTheme.softAccent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: const Color(0xFF2F4AAE)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: const TextStyle(
                      fontSize: 13.5, height: 1.4, color: Color(0xFF2F4AAE))),
            ),
          ],
        ),
      );
}

/// A quiet line with an icon, at the foot of a tab.
class _Note extends StatelessWidget {
  const _Note(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: _Tone.subtle),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: const TextStyle(
                      fontSize: 12.5, height: 1.45, color: _Tone.subtle)),
            ),
          ],
        ),
      );
}

/// Label / value pairs in two columns.
class _Facts extends StatelessWidget {
  const _Facts(this.rows);
  final List<(String, Widget)> rows;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 84,
                    child: Text(rows[i].$1,
                        style: const TextStyle(
                            fontSize: 13.5, color: _Tone.subtle, height: 1.4)),
                  ),
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: const TextStyle(
                          fontSize: 13.5, color: TijoriTheme.ink, height: 1.4),
                      child: rows[i].$2,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
}

/// The white card every item sits in.
class _Card extends StatelessWidget {
  const _Card({required this.children, super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: TijoriTheme.line),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 14),
              children[i],
            ],
          ],
        ),
      );
}

/// Small caps label inside a card ("ASKED FOR", "WHAT THEY DID").
class _CapsLabel extends StatelessWidget {
  const _CapsLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: const TextStyle(
          fontSize: 11.5,
          letterSpacing: 0.8,
          fontWeight: FontWeight.w600,
          color: _Tone.subtle));
}

/// "Report a problem", small and centred under a card's buttons.
class _ReportLink extends StatelessWidget {
  const _ReportLink({required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton.icon(
          onPressed: onPressed,
          style: TextButton.styleFrom(foregroundColor: _Tone.subtle),
          icon: const Icon(Icons.outlined_flag, size: 16),
          label: const Text('Report a problem',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
        ),
      );
}

/// One line of a share's access log, joined to the next by a thin rule.
class _LogEntry extends StatelessWidget {
  const _LogEntry(
      {required this.downloaded, required this.at, required this.last});
  final bool downloaded;
  final String at;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final tone = downloaded ? _Tone.blue : _Tone.grey;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration:
                      BoxDecoration(color: tone.bg, shape: BoxShape.circle),
                  child: Icon(
                      downloaded
                          ? Icons.download_rounded
                          : Icons.visibility_outlined,
                      size: 15,
                      color: tone.ink),
                ),
                if (!last)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: TijoriTheme.line,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(downloaded ? 'Downloaded a file' : 'Opened',
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: TijoriTheme.ink)),
                  Text(at,
                      style:
                          const TextStyle(fontSize: 12.5, color: _Tone.subtle)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Days from today to [d], counting calendar days.
int _daysUntil(DateTime d) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final l = d.toLocal();
  return DateTime(l.year, l.month, l.day).difference(today).inDays;
}

const _buttonShape =
    RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)));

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
        final progress = deliveryOpenProgress(item, file, name);
        final close = showTransferPanel(context, progress);
        try {
          final opened = await openStreamOutsideTijori(
            name: name,
            mimeType: file.mimeType,
            download: (sink) => state.downloadDeliveryStream(item, file, sink,
                onProgress: (done) => progress
                    .reportBytes((done * file.sizeBytes).round()),
                onRetry: progress.retrying),
          );
          close();
          if (!opened) {
            messenger.showSnackBar(
                const SnackBar(content: Text('No app found to open this file')));
          }
        } finally {
          close();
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

    final fileCount = item.files.length;
    return _Card(
      children: [
        _FirmHeader(
          name: item.partnerName,
          below: _SenderCheck(connected: item.connected),
        ),
        Text(
          item.title.isEmpty ? state.categoryName(item.category) : item.title,
          style: const TextStyle(
              fontSize: 18, fontWeight: FontWeight.w700, color: TijoriTheme.ink),
        ),
        _Facts([
          (
            'Category',
            Align(
              alignment: Alignment.centerLeft,
              child: _Pill(state.categoryName(item.category), _Tone.grey),
            ),
          ),
          if (item.sentBy.isNotEmpty)
            (
              'Sent by',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.sentBy),
                  const Text('Name given by the firm',
                      style: TextStyle(fontSize: 12, color: _Tone.subtle)),
                ],
              ),
            ),
          if (details != null && _forPerson != null)
            (
              'For',
              Text(_forPerson!,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          if (details != null)
            for (final e in details.entries) (e.key, Text(e.value)),
        ]),
        if (details == null)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            decoration: BoxDecoration(
              color: TijoriTheme.bg,
              border: Border.all(color: _Tone.divider),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const _IconTile(Icons.lock_outline, _Tone.blue, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    fileCount == 0
                        ? 'Details only, no files'
                        : '$fileCount file${fileCount == 1 ? '' : 's'} attached',
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: TijoriTheme.ink),
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    shape: _buttonShape,
                    foregroundColor: TijoriTheme.accentInk,
                    side: const BorderSide(color: Color(0xFFC9D1F5)),
                    backgroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _opening ? null : _preview,
                  icon: const Icon(Icons.visibility_outlined, size: 17),
                  label: Text(_opening ? 'Opening…' : 'Preview'),
                ),
              ],
            ),
          )
        else if (fileCount > 0)
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: _Tone.divider),
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (var i = 0; i < fileCount; i++) ...[
                    if (i > 0) const Divider(height: 1, color: _Tone.divider),
                    InkWell(
                      onTap: _opening ? null : () => _openFile(i),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Row(
                          children: [
                            _IconTile(
                                item.files[i].mimeType.startsWith('image/')
                                    ? Icons.image_outlined
                                    : item.files[i].mimeType
                                            .startsWith('audio/')
                                        ? Icons.mic_none
                                        : Icons.picture_as_pdf_outlined,
                                _Tone.blue,
                                size: 36),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(names?[i] ?? 'Document',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: TijoriTheme.ink)),
                                  Text(item.files[i].sizeLabel,
                                      style: const TextStyle(
                                          fontSize: 12, color: _Tone.subtle)),
                                ],
                              ),
                            ),
                            const Icon(Icons.visibility_outlined,
                                size: 18, color: TijoriTheme.accentInk),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        _Strip(
          icon: Icons.schedule,
          tone: soon ? const _Tone(Color(0xFFFDECEA), _Tone.danger) : _Tone.amber,
          child: Text(days == 0
              ? 'Deleted today if not approved'
              : 'Deleted in $days day${days == 1 ? '' : 's'} if not approved'),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        shape: _buttonShape,
                        foregroundColor: TijoriTheme.ink,
                        side: const BorderSide(color: Color(0xFFD5DAE3)),
                      ),
                      onPressed: widget.busy ? null : widget.onReject,
                      child: const Text('Reject'),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(shape: _buttonShape),
                      onPressed: widget.busy ? null : widget.onApprove,
                      icon: const Icon(Icons.check_rounded, size: 19),
                      label: Text(widget.busy ? 'Saving…' : 'Approve & save'),
                    ),
                  ),
                ),
              ],
            ),
            _ReportLink(onPressed: widget.busy ? null : widget.onReport),
          ],
        ),
      ],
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
