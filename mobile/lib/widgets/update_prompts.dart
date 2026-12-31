import 'package:flutter/material.dart';

import '../core/app_store_page.dart';
import '../core/update_service.dart';
import '../theme.dart';

/// Tijori's app icon tile, as on the update screens.
class UpdateAppIcon extends StatelessWidget {
  const UpdateAppIcon({super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: 48,
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            gradient: TijoriTheme.glyph,
            borderRadius: BorderRadius.circular(14)),
        child: const Text('T',
            style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w700)),
      );
}

/// Offers an optional update once: a sheet on Android (download in the
/// background), an alert on iPhone (open the App Store).
Future<void> showUpdateOffer(BuildContext context, UpdateService updates) {
  if (updates.platform == UpdatePlatform.ios) {
    final canOpen = updates.iosStoreId.isNotEmpty;
    return showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog.adaptive(
        key: const Key('update-offer-ios'),
        title: const Text('A new version of Tijori is available'),
        content: Text(canOpen
            ? 'Update from the App Store to get the latest improvements.'
            : 'Update Tijori from the App Store to get the latest improvements.'),
        actions: [
          if (canOpen)
            TextButton(
              key: const Key('update-open-store'),
              onPressed: () {
                Navigator.pop(dialog);
                updates.offerHandled();
                openAppStorePage(updates.iosStoreId);
              },
              child: const Text('Open App Store'),
            ),
          TextButton(
            key: const Key('update-not-now'),
            onPressed: () {
              Navigator.pop(dialog);
              updates.notNow();
            },
            child: const Text('Not now'),
          ),
        ],
      ),
    ).whenComplete(() {
      // Dismissed without choosing: ask again at the next check.
      updates.offerHandled();
    });
  }
  return showModalBottomSheet<void>(
    context: context,
    // As tall as it needs, scrolling on short screens (landscape).
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        key: const Key('update-offer-android'),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                      color: const Color(0xFFD9DEE8),
                      borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 14),
            const UpdateAppIcon(),
            const SizedBox(height: 12),
            const Text('A new version of Tijori is available',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: TijoriTheme.brand)),
            const SizedBox(height: 6),
            const Text(
                'It downloads in the background while you keep using Tijori. '
                'Your records stay as they are.',
                style: TextStyle(
                    fontSize: 13.5, height: 1.5, color: Color(0xFF4A5468))),
            if (updates.latestBuild != null) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                    color: TijoriTheme.softAccent,
                    borderRadius: BorderRadius.circular(999)),
                child: Text('Version ${updates.latestBuild}',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: TijoriTheme.accentInk)),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('update-start'),
                onPressed: () {
                  Navigator.pop(sheet);
                  updates.startDownload();
                },
                child: const Text('Update'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                key: const Key('update-not-now'),
                onPressed: () {
                  Navigator.pop(sheet);
                  updates.notNow();
                },
                child: const Text('Not now'),
              ),
            ),
          ],
        ),
      ),
    ),
  ).whenComplete(() {
    // Swiped away without choosing: ask again at the next check.
    if (updates.stage == UpdateStage.offered) updates.offerHandled();
  });
}

/// Above every screen: "Downloading the update…", then "Update downloaded
/// · Restart". Never blocks anything.
class UpdateBarLayer extends StatelessWidget {
  const UpdateBarLayer({super.key, required this.updates, required this.child});

  final UpdateService updates;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          child,
          ListenableBuilder(
            listenable: updates,
            builder: (context, _) {
              final stage = updates.stage;
              if (updates.required ||
                  (stage != UpdateStage.downloading &&
                      stage != UpdateStage.ready)) {
                return const SizedBox.shrink();
              }
              return Positioned(
                left: 12,
                right: 12,
                bottom: 76 + MediaQuery.paddingOf(context).bottom,
                child: Material(
                  color: TijoriTheme.brand,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                    child: stage == UpdateStage.downloading
                        ? const Column(
                            key: Key('update-downloading'),
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Downloading the update…',
                                  style: TextStyle(
                                      color: Colors.white, fontSize: 13)),
                              SizedBox(height: 9),
                              ClipRRect(
                                borderRadius:
                                    BorderRadius.all(Radius.circular(2)),
                                child: LinearProgressIndicator(
                                    minHeight: 4,
                                    color: Color(0xFF8FA2FF),
                                    backgroundColor: Color(0x33FFFFFF)),
                              ),
                            ],
                          )
                        : Row(
                            key: const Key('update-ready'),
                            children: [
                              const Expanded(
                                child: Text('Update downloaded',
                                    style: TextStyle(
                                        color: Colors.white, fontSize: 13)),
                              ),
                              TextButton(
                                key: const Key('update-restart'),
                                onPressed: updates.restartToUpdate,
                                style: TextButton.styleFrom(
                                    foregroundColor: const Color(0xFFAFC0FF)),
                                child: const Text('Restart',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w700)),
                              ),
                            ],
                          ),
                  ),
                ),
              );
            },
          ),
        ],
      );
}
