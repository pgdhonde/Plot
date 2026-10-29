import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/platform.dart';
import '../models/device_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';
import 'lock_screen.dart';

/// More → Your devices (ADR-007): the devices that hold this account's keys.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  late Future<(List<DeviceInfo>, DeviceApprovals)> _devices = _load();

  /// The server's list, and which of those the signed list approves.
  Future<(List<DeviceInfo>, DeviceApprovals)> _load() async {
    final state = context.read<AppState>();
    final devices = await state.loadDevices();
    DeviceApprovals approvals;
    try {
      approvals = await state.loadDeviceApprovals();
    } catch (_) {
      approvals = const DeviceApprovals(verified: false);
    }
    return (devices, approvals);
  }

  void _reload() {
    setState(() {
      _devices = _load();
    });
  }

  Future<void> _approve(DeviceInfo d) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await confirmWithPassword(context,
        reason: 'Approve "${d.name}" only if it is your own phone or '
            'computer. Approving needs your password.');
    if (!ok) return;
    try {
      await state.approveDevice(d);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text("Couldn't approve: $e")));
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text('"${d.name}" approved.')));
    if (mounted) _reload();
  }

  String _date(DateTime? d) =>
      d == null ? '—' : DateFormat('d MMM yyyy').format(d.toLocal());

  Future<void> _remove(DeviceInfo d) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    if (AppPlatform.isWeb) {
      // App-only (ADR-008 §4).
      messenger.showSnackBar(const SnackBar(content: Text(appOnlyMessage)));
      return;
    }
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "${d.name.isEmpty ? 'this device' : d.name}"?'),
        content: const Text(
          'It is signed out straight away and its copy of your keys is '
          'deleted. If it was lost while unlocked, also change your password.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB3261E)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final password = await askPassword(context,
        reason: 'Removing a device needs your password.');
    if (password == null || password.isEmpty) return;
    try {
      await state.removeDevice(d.id, password);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(e.statusCode == 403
              ? 'Wrong password. Nothing was changed.'
              : e.message)));
      return;
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content: Text("You're offline. Connect to remove a device.")));
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text('"${d.name}" was removed.')));
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: const Text('Your devices')),
      body: FutureBuilder<(List<DeviceInfo>, DeviceApprovals)>(
        future: _devices,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: TextButton(
                  onPressed: _reload,
                  child: const Text("Couldn't load your devices. Try again")),
            );
          }
          final (all, approvals) = snap.data!;
          final active = [
            for (final d in all)
              if (d.active) d
          ];
          final removed = [
            for (final d in all)
              if (!d.active) d
          ];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (!approvals.verified) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFDECEA),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    "Tijori couldn't verify your device list, so no other "
                    'device is treated as yours. Remove any device you '
                    "don't recognise, and contact Tijori support.",
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                '${active.length} of 5 devices can open your details.',
                style: const TextStyle(color: TijoriTheme.muted),
              ),
              const SizedBox(height: 12),
              Surface(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (i, d) in active.indexed) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.devices_outlined),
                        title: Text(d.name.isEmpty ? 'Device' : d.name),
                        subtitle: Text(
                          [
                            if (d.thisDevice) 'This device',
                            if (d.kind == 'browser') 'Browser',
                            if (d.kind == 'browser-temporary')
                              'Temporary browser',
                            'Added ${_date(d.addedAt)}',
                            'Last used ${_date(d.lastUsedAt)}',
                            if (!d.thisDevice && !approvals.approves(d))
                              'Not approved by you',
                            if (d.staleAt(now)) 'Still yours?',
                          ].join(' · '),
                        ),
                        trailing: d.thisDevice
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (approvals.verified &&
                                      !approvals.approves(d))
                                    TextButton(
                                      onPressed: () => _approve(d),
                                      child: const Text('Approve'),
                                    ),
                                  TextButton(
                                    onPressed: () => _remove(d),
                                    child: const Text('Remove'),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ],
                ),
              ),
              if (removed.isNotEmpty) ...[
                const SizedBox(height: 20),
                const Text('Removed',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                for (final d in removed)
                  Text(
                      '${d.name.isEmpty ? 'Device' : d.name} · '
                      'added ${_date(d.addedAt)}',
                      style: const TextStyle(color: TijoriTheme.muted)),
              ],
              const SizedBox(height: 20),
              const Text(
                'Lost a device? Remove it here from any other device. To set '
                'up a new one, sign in on it and use a backup code.',
                style: TextStyle(fontSize: 12.5, color: TijoriTheme.muted),
              ),
            ],
          );
        },
      ),
    );
  }
}
