import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../widgets/password_field.dart';
import '../core/api_client.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// Permanently delete the account and everything the user created.
/// Needs the password again plus typing DELETE.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _deleting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
    _password.addListener(() => setState(() {}));
    // Whether deleting here cancels the Play subscription (ADR-018).
    context.read<AppState>().loadPlansLive();
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  bool get _ready =>
      _confirm.text.trim() == 'DELETE' && _password.text.isNotEmpty;

  Future<void> _delete({bool skipPlayCancel = false}) async {
    setState(() {
      _deleting = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await context
          .read<AppState>()
          .deleteAccount(_password.text, skipPlayCancel: skipPlayCancel);
      // Signed out: back to the start screen.
      navigator.popUntil((route) => route.isFirst);
    } on ApiException catch (e) {
      if (e.statusCode == 409 && mounted) {
        // Google Play couldn't cancel the subscription; nothing was deleted.
        setState(() => _deleting = false);
        return _cancelFailed();
      }
      setState(() {
        _deleting = false;
        _error = switch (e.statusCode) {
          403 => 'Incorrect password.',
          429 => 'Too many attempts. Please try again later.',
          _ => e.message,
        };
      });
    } catch (_) {
      setState(() {
        _deleting = false;
        _error = 'Could not delete your account. Try again.';
      });
    }
  }

  /// ADR-018 decision 11: the person decides — try again, cancel it in
  /// Google Play themselves, or delete anyway.
  Future<void> _cancelFailed() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('play-cancel-failed'),
        title: const Text("We couldn't cancel your Google Play subscription"),
        content: const Text(
            "Nothing has been deleted. If you delete your account now, "
            'Google Play will keep charging you until you cancel the '
            'subscription there.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'self'),
            child: const Text('Cancel it myself'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'anyway'),
            child: const Text('Delete anyway'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'retry'),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'retry':
        await _delete();
      case 'anyway':
        await _delete(skipPlayCancel: true);
      case 'self':
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Cancel in Google Play'),
            content: const Text(
                'Open the Play Store, tap your profile picture, then '
                'Payments & subscriptions → Subscriptions → Tijori.ai → '
                'Cancel subscription. Then come back and delete your '
                'account.'),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFC5221F);
    return Scaffold(
      appBar: AppBar(title: const Text('Delete account')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'This permanently deletes your Tijori account. It cannot be '
            'undone.',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 14),
          const _PlayPlanNote(),
          const _ApplePlanNote(),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What will be deleted',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: 8),
                  Text('• Every record you created, with its details, '
                      'documents, tasks and guided plans'),
                  Text('• Your family, if you are its only member '
                      '(with its people list)'),
                  Text('• Everything you shared — people lose access'),
                  Text('• Records others shared with you'),
                  Text('• Your encryption keys, Tijori ID and settings'),
                  SizedBox(height: 10),
                  Text(
                    'If others are members of your family, the family stays '
                    'for them; only your records are removed. A security '
                    'log of account activity is kept without your details.',
                    style: TextStyle(color: TijoriTheme.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          PasswordField(
            controller: _password,
            label: 'Your password',
            enabled: !_deleting,
            border: const OutlineInputBorder(),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _confirm,
            enabled: !_deleting,
            decoration: const InputDecoration(
              labelText: 'Type DELETE to confirm',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: red)),
          ],
          const SizedBox(height: 18),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: red),
            onPressed: _ready && !_deleting ? _delete : null,
            child: Text(_deleting ? 'Deleting…' : 'Delete my account'),
          ),
        ],
      ),
    );
  }
}

/// A plan bought on iPhone (ADR-018 phase 5): Apple doesn't let Tijori
/// cancel it, so the person cancels it themselves. Warns only; deleting
/// stays possible. A plan shared with them through Apple Family Sharing
/// isn't theirs to cancel.
class _ApplePlanNote extends StatelessWidget {
  const _ApplePlanNote();

  static const _ink = Color(0xFF8A1C12);
  static const _steps = 'To cancel: open Settings on your iPhone, tap your '
      'name, then Subscriptions → Tijori.ai → Cancel Subscription.';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final plan = state.accountPlan;
    if (plan == null || !plan.isApple) return const SizedBox.shrink();
    final billing = state.billing;
    final onIphone = billing?.isApple == true;
    if (plan.isAppleShare) {
      return _box(
        key: 'apple-plan-note',
        warn: false,
        child: const Text(
            'Your plan is shared with you through Apple Family Sharing. '
            "Deleting your account doesn't change the subscription of the "
            "person who bought it, and they won't be charged differently."),
      );
    }
    // Unknown counts as renewing: better to warn than not.
    if (plan.autoRenewing == false) {
      return _box(
        key: 'apple-plan-note',
        child: const Text(
            'Your plan was bought through the App Store. Deleting your '
            "account doesn't give a refund. Refunds follow Apple's policy."),
      );
    }
    return _box(
      key: 'apple-plan-note',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(children: [
            Icon(Icons.warning_amber_rounded, color: _ink),
            SizedBox(width: 8),
            Expanded(
              child: Text('Cancel your App Store subscription first',
                  style: TextStyle(color: _ink, fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 8),
          Text(onIphone
              ? "Deleting your Tijori account doesn't cancel your "
                  "subscription, and Apple doesn't let Tijori cancel it for "
                  'you. Apple will keep charging you until you cancel it.'
              : "Your plan was bought on iPhone. Deleting your account doesn't "
                  "cancel it, and Apple doesn't let Tijori cancel it. Cancel "
                  'it on your iPhone: Settings → your name → Subscriptions → '
                  'Tijori.ai.'),
          if (onIphone) ...[
            const SizedBox(height: 8),
            const Text(_steps),
            const SizedBox(height: 10),
            OutlinedButton(
              key: const ValueKey('open-apple-subscriptions'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _ink,
                backgroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFFF4C7BE)),
              ),
              onPressed: () => billing!.openManageSubscriptions(),
              child: const Text('Open subscriptions'),
            ),
          ],
          const SizedBox(height: 8),
          const Text(
              "Your plan stays active until the end of the year you've paid "
              'for, so you can download your data first. Deleting your '
              "account doesn't give a refund; refunds follow Apple's policy.",
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5)),
        ],
      ),
    );
  }

  static Widget _box(
          {required String key, required Widget child, bool warn = true}) =>
      Container(
        key: ValueKey(key),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: warn ? const Color(0xFFFFF1EE) : const Color(0xFFEFF2FF),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: warn ? const Color(0xFFF4C7BE) : const Color(0xFFCBD3F5)),
        ),
        child: child,
      );
}

/// A plan bought through Google Play: deleting the account doesn't cancel
/// it (ADR-018). Warns only; deleting stays possible.
class _PlayPlanNote extends StatelessWidget {
  const _PlayPlanNote();

  static const _ink = Color(0xFF8A1C12);

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final plan = state.accountPlan;
    if (plan == null || !plan.isPlay) return const SizedBox.shrink();
    // Unknown counts as renewing: better to warn than not.
    final renewing = plan.autoRenewing != false;
    // This app can read the Play purchase (Android with billing) and the
    // server cancels it at deletion: say so instead of asking them to.
    final weCancel = renewing &&
        state.billing != null &&
        !state.billing!.isApple &&
        state.playCancelOnDelete;
    if (weCancel) {
      return Container(
        key: const ValueKey('play-plan-note'),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFEFF2FF),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFCBD3F5)),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.info_outline, color: TijoriTheme.ink),
              SizedBox(width: 8),
              Expanded(
                child: Text('Your Google Play subscription will be cancelled',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
            SizedBox(height: 8),
            Text('When you delete your account, we cancel your Tijori.ai '
                "subscription in Google Play, so you won't be charged again. "
                "Deleting your account doesn't give a refund; refunds follow "
                "Google Play's policy."),
            SizedBox(height: 8),
            Text("If we can't cancel it, we'll tell you before anything is "
                'deleted.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5)),
          ],
        ),
      );
    }
    return Container(
      key: const ValueKey('play-plan-note'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1EE),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF4C7BE)),
      ),
      child: renewing
          ? const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.warning_amber_rounded, color: _ink),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text('Cancel your Google Play subscription first',
                        style: TextStyle(
                            color: _ink, fontWeight: FontWeight.w700)),
                  ),
                ]),
                SizedBox(height: 8),
                Text("Deleting your Tijori account doesn't cancel your "
                    'subscription. Google Play will keep charging you until '
                    'you cancel it there.'),
                SizedBox(height: 8),
                Text('To cancel: open the Play Store, tap your profile '
                    'picture, then Payments & subscriptions → Subscriptions '
                    '→ Tijori.ai → Cancel subscription.'),
                SizedBox(height: 8),
                Text("Your plan stays active until the end of the year "
                    "you've paid for, so you can download your data first.",
                    style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5)),
              ],
            )
          : const Text(
              "Your plan was bought through Google Play. Deleting your "
              "account doesn't give a refund. Refunds follow Google Play's "
              'policy.'),
    );
  }
}
