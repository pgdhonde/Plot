import 'package:flutter/material.dart';

import '../core/transfer_progress.dart';
import '../models/attachment_models.dart';
import '../models/inbox_models.dart';
import '../state/app_state.dart';
import 'transfer_panel.dart';

/// The files of [item] a firm sent in chunks (over 10 MB, ADR-023
/// Addendum B): the ones the progress panel counts.
List<DeliveryFile> largeDeliveryFiles(InboxItem item) => [
      for (final f in item.files)
        if (f.isStream && f.sizeBytes > attachmentMaxBytes) f,
    ];

/// Saves [item] to the vault ([AppState.acceptDelivery]), with the
/// progress panel while a file over 10 MB is downloaded, encrypted for the
/// family and uploaded again. Errors are passed on; the panel is closed
/// either way.
Future<void> saveDeliveryWithProgress(
  BuildContext context,
  AppState state,
  InboxItem item, {
  String? categoryId,
  String? familyId,
}) async {
  final large = largeDeliveryFiles(item);
  if (large.isEmpty) {
    await state.acceptDelivery(item,
        categoryId: categoryId, familyId: familyId);
    return;
  }
  final total = large.fold<int>(0, (n, f) => n + f.sizeBytes);
  final from = item.partnerName.isEmpty ? '' : ' from ${item.partnerName}';
  String line(int i) => large.length == 1
      ? '${megabytes(total)} MB$from'
      : '${megabytes(large[i].sizeBytes)} MB$from · file ${i + 1} of '
          '${large.length}';
  final progress = TransferProgress(
    title: 'Saving to your vault',
    steps: const [
      TransferStep('Downloading, encrypting for your family and saving'),
    ],
    keepOpen: 'Keep Tijori open and the screen on. If you leave or the phone '
        'locks, saving may stop and the document stays waiting here.',
  )
    ..startStep(0, totalBytes: total)
    ..setFile(line(0));
  final close = showTransferPanel(context, progress);
  try {
    await state.acceptDelivery(
      item,
      categoryId: categoryId,
      familyId: familyId,
      onFileProgress: (file, done) {
        final i = large.indexOf(file);
        if (i < 0) return;
        final before =
            large.sublist(0, i).fold<int>(0, (n, f) => n + f.sizeBytes);
        progress
          ..setFile(line(i))
          ..reportBytes(before + (done * file.sizeBytes).round());
      },
      onRetry: progress.retrying,
    );
  } finally {
    close();
  }
}

/// The panel while a firm's large file is downloaded and checked before it
/// opens in another app.
TransferProgress deliveryOpenProgress(
        InboxItem item, DeliveryFile file, String name) =>
    TransferProgress(
      title: 'Opening $name',
      steps: const [TransferStep('Downloading and checking')],
      keepOpen: 'It opens once every piece has been checked. Keep Tijori '
          'open.',
    )
      ..startStep(0, totalBytes: file.sizeBytes)
      ..setFile('${megabytes(file.sizeBytes)} MB'
          '${item.partnerName.isEmpty ? '' : ' from ${item.partnerName}'}');
