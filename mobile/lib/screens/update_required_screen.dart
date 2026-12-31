import 'package:flutter/material.dart';

import '../core/app_store_page.dart';
import '../core/update_service.dart';
import '../theme.dart';
import '../widgets/update_prompts.dart';

/// This build is below the server's minimum (GET /app/version): shown
/// instead of everything else, before sign-in, with no way past it except
/// updating. Android: Google Play's full-screen update. iPhone: Tijori's
/// App Store page.
class UpdateRequiredScreen extends StatefulWidget {
  const UpdateRequiredScreen({super.key, required this.updates});

  final UpdateService updates;

  @override
  State<UpdateRequiredScreen> createState() => _UpdateRequiredScreenState();
}

class _UpdateRequiredScreenState extends State<UpdateRequiredScreen> {
  bool _busy = false;
  String? _note;

  bool get _ios => widget.updates.platform == UpdatePlatform.ios;

  /// iPhone without a store number: no button, just the words.
  bool get _canOpen => !_ios || widget.updates.iosStoreId.isNotEmpty;

  Future<void> _update() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    final ok = _ios
        ? await openAppStorePage(widget.updates.iosStoreId)
        : await widget.updates.updateNow();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _note = _ios
            ? 'Couldn\'t open the App Store. Please update Tijori from the App Store.'
            : 'Couldn\'t start the update. Please update Tijori from Google Play.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = _ios ? 'the App Store' : 'Google Play';
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const UpdateAppIcon(),
                const SizedBox(height: 18),
                const Text('Please update Tijori to continue',
                    key: Key('update-required-title'),
                    style: TextStyle(
                        fontSize: 22,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        color: TijoriTheme.brand)),
                const SizedBox(height: 10),
                const Text(
                    'This version of Tijori is no longer supported. The new '
                    'version keeps your records safe and working with the '
                    'latest features.',
                    style: TextStyle(
                        fontSize: 14, height: 1.5, color: Color(0xFF4A5468))),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: TijoriTheme.softAccent,
                      borderRadius: BorderRadius.circular(14)),
                  child: const Text(
                      'Nothing is lost: your records are kept, encrypted, in '
                      'your account.',
                      style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: TijoriTheme.accentInk)),
                ),
                if (_note != null) ...[
                  const SizedBox(height: 14),
                  Text(_note!,
                      key: const Key('update-required-note'),
                      style: const TextStyle(
                          fontSize: 13, color: Color(0xFFB3261E))),
                ],
                const Spacer(),
                if (_canOpen)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const Key('update-now'),
                      onPressed: _busy ? null : _update,
                      child: Text(_busy ? 'Opening…' : 'Update now'),
                    ),
                  )
                else
                  Text('Update Tijori from $store.',
                      key: const Key('update-from-store'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: TijoriTheme.brand)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
