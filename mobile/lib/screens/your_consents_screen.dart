import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/consent_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';
import 'privacy_policy_screen.dart';

/// Privacy & Data Controls → Your consents (ADR-015): where each consent
/// stands, the dated history, and marketing on / off. Every change is saved
/// to the consent ledger first; if that fails, nothing changes on screen.
class YourConsentsScreen extends StatefulWidget {
  const YourConsentsScreen({super.key});

  @override
  State<YourConsentsScreen> createState() => _YourConsentsScreenState();
}

class _YourConsentsScreenState extends State<YourConsentsScreen> {
  List<ConsentStatus>? _status;
  List<ConsentEvent> _history = const [];
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    try {
      final status = await state.loadConsentStatus();
      final history = await state.loadConsentHistory();
      if (!mounted) return;
      setState(() {
        _status = status;
        _history = history;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't load your consents. Try again.");
      }
    }
  }

  Future<void> _record(String purpose, String action, String how) async {
    setState(() => _saving = true);
    try {
      await context.read<AppState>().recordConsent(
            purpose: purpose,
            action: action,
            affirmativeAction: how,
          );
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("Couldn't save your choice. Nothing changed; "
                'try again.')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('Your consents')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            ContentWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'What you have agreed to, and when. Each choice is kept in '
                    'a record that can only be added to.',
                    style: TextStyle(color: TijoriTheme.muted, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  if (_error != null)
                    Card(
                      child: ListTile(
                        title: Text(_error!),
                        trailing: TextButton(
                            onPressed: _load, child: const Text('Try again')),
                      ),
                    )
                  else if (status == null)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else ...[
                    for (final s in status) ...[
                      _StatusCard(
                        status: s,
                        saving: _saving,
                        onMarketing: (on) => _record(
                            s.purpose,
                            on ? 'granted' : 'withdrawn',
                            'tapped_toggle'),
                        onAgree: () => _record(
                            s.purpose, 'granted', 'tapped_button'),
                      ),
                      const SizedBox(height: 10),
                    ],
                    const SizedBox(height: 14),
                    const Overline('History'),
                    const SizedBox(height: 8),
                    if (_history.isEmpty)
                      const Text('Nothing recorded yet.',
                          style: TextStyle(color: TijoriTheme.muted))
                    else
                      Card(
                        margin: EdgeInsets.zero,
                        child: Column(
                          children: [
                            for (final (i, e) in _history.indexed) ...[
                              if (i > 0) const Divider(height: 1),
                              _HistoryTile(event: e),
                            ],
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String purposeTitle(String purpose) => switch (purpose) {
      'privacy_notice' => 'Privacy Notice',
      'terms' => 'Terms & Conditions',
      'age_18_plus' => 'I am 18 or older',
      'marketing_email' => 'Product news and offers by email',
      'sharing_grant' => 'Sharing a record',
      _ => purpose,
    };

String actionLabel(String? action) => switch (action) {
      'granted' => 'Agreed',
      'refused' => 'Not agreed',
      'withdrawn' => 'Withdrawn',
      'superseded' => 'Replaced',
      _ => 'Not recorded',
    };

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.status,
    required this.saving,
    required this.onMarketing,
    required this.onAgree,
  });

  final ConsentStatus status;
  final bool saving;
  final ValueChanged<bool> onMarketing;
  final VoidCallback onAgree;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final when =
        s.at == null ? '' : ' · ${DateFormat('d MMM yyyy').format(s.at!)}';
    final version = s.noticeVersion == null ? '' : ' · ${s.noticeVersion}';
    if (s.canWithdraw) {
      return Card(
        margin: EdgeInsets.zero,
        child: SwitchListTile(
          title: Text(s.title,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${actionLabel(s.action)}$when'),
          value: s.granted,
          onChanged: saving ? null : onMarketing,
        ),
      );
    }
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('${actionLabel(s.action)}$version$when',
                style: const TextStyle(color: TijoriTheme.muted)),
            if (s.outdated || (s.action == null && s.purpose == 'privacy_notice')) ...[
              const SizedBox(height: 10),
              Text(
                s.outdated
                    ? 'Updated: version ${s.currentVersion} replaces the one '
                        'you agreed to.'
                    : 'Please review and agree.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const PrivacyPolicyScreen())),
                    child: const Text('Read it'),
                  ),
                  FilledButton(
                    onPressed: saving ? null : onAgree,
                    child: const Text('I agree'),
                  ),
                ],
              ),
            ] else if (s.purpose == 'privacy_notice' ||
                s.purpose == 'age_18_plus') ...[
              const SizedBox(height: 6),
              const Text(
                'Needed to use Tijori. To withdraw it, delete your account '
                '(More → Delete account).',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.event});

  final ConsentEvent event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final what = e.purpose == 'sharing_grant'
        ? '${e.action == 'withdrawn' ? 'Stopped sharing' : 'Shared'} '
            '${e.categories.join(', ')}'
            '${e.recipient == null ? '' : ' with ${e.recipient}'}'
        : '${purposeTitle(e.purpose)}: ${actionLabel(e.action)}';
    final where = e.channel == 'unknown' ? '' : ' · ${e.channel}';
    return ListTile(
      dense: true,
      title: Text(what),
      subtitle: Text(
          '${DateFormat('d MMM yyyy, h:mm a').format(e.at)}$where'
          '${e.noticeVersion.isEmpty ? '' : ' · ${e.noticeVersion}'}'),
    );
  }
}
