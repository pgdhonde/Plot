import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_lock.dart';
import '../core/data_export.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// Download my data (ADR-018 §5): every record and document this account
/// can open, decrypted on this device and saved as one ZIP file. The server
/// never sees the content.
class DownloadDataScreen extends StatefulWidget {
  const DownloadDataScreen({super.key, this.save});

  /// Saves the ZIP; the system save dialog by default (tests pass a fake).
  /// Returns false when the person cancels.
  final Future<bool> Function(String fileName, Uint8List bytes)? save;

  @override
  State<DownloadDataScreen> createState() => _DownloadDataScreenState();
}

Future<bool> _saveWithDialog(String fileName, Uint8List bytes) async {
  final uri = await OutsideApp.run(() => FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'application/zip',
        dialogTitle: 'Save your Tijori data',
      ));
  return uri != null;
}

/// Everything this account can open, decrypted here.
Future<List<ExportRecord>> collectExport(
  AppState state, {
  void Function(String)? progress,
}) async {
  final out = <ExportRecord>[];
  for (final family in state.families) {
    progress?.call('Reading the ${family.name} family…');
    final records = await state.recordsInFamily(family.id);
    for (final r in records) {
      final values = await state.decryptRecord(r);
      final files = <ExportFile>[];
      final large = <String>[];
      var missing = 0;
      try {
        final items = await state.loadAttachments(r.id, record: r);
        for (final item in items) {
          if (item.sizeBytes > exportFileMaxBytes) {
            large.add(item.name);
            continue;
          }
          progress?.call('Downloading ${item.name}…');
          try {
            files.add(ExportFile(
                name: item.name, bytes: await state.downloadAttachment(item)));
          } catch (_) {
            missing++;
          }
        }
      } catch (_) {
        // No files, or none this account can open.
      }
      out.add(ExportRecord(
        family: family.name,
        category: state.categoryName(r.category),
        title: r.title,
        values: values,
        files: files,
        missingFiles: missing,
        largeFiles: large,
      ));
    }
  }
  return out;
}

class _DownloadDataScreenState extends State<DownloadDataScreen> {
  bool _busy = false;
  String _step = '';
  String? _done;

  Future<void> _download() async {
    final state = context.read<AppState>();
    setState(() {
      _busy = true;
      _done = null;
      _step = 'Getting ready…';
    });
    try {
      final records = await collectExport(state,
          progress: (s) => mounted ? setState(() => _step = s) : null);
      if (!mounted) return;
      setState(() => _step = 'Making the file…');
      final now = DateTime.now();
      final zip = await buildDataZip(
          account: state.email, at: now, records: records);
      final saved =
          await (widget.save ?? _saveWithDialog)(exportFileName(now), zip);
      if (!mounted) return;
      final files = records.fold<int>(0, (n, r) => n + r.files.length);
      final missing = records.fold<int>(0, (n, r) => n + r.missingFiles);
      final large = records.fold<int>(0, (n, r) => n + r.largeFiles.length);
      setState(() => _done = saved
          ? 'Saved: ${records.length} records and $files documents.'
              '${missing > 0 ? ' $missing documents could not be downloaded.' : ''}'
              '${large > 0 ? ' $large large documents (over 50 MB) are not '
                  'in the file: open each from its record to save it.' : ''}'
          : 'Not saved.');
    } catch (_) {
      if (!mounted) return;
      setState(() =>
          _done = "Couldn't download your data. Check your connection and "
              'try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Download my data')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            'Save a copy of every record and document you can open in '
            'Tijori, as one ZIP file: a readable PDF of your records, the '
            'same details as a data file, and your documents.',
            style: TextStyle(height: 1.4),
          ),
          const SizedBox(height: 10),
          const Text(
            'Everything is decrypted on this device; Tijori never sees it. '
            'The file itself is not encrypted, so keep it somewhere safe and '
            'delete it when you no longer need it.',
            style: TextStyle(height: 1.4, color: TijoriTheme.muted),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('download-data'),
            onPressed: _busy ? null : _download,
            icon: const Icon(Icons.download_outlined),
            label: Text(_busy ? 'Working…' : 'Download my data'),
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(_step, style: const TextStyle(color: TijoriTheme.muted)),
          ],
          if (_done != null) ...[
            const SizedBox(height: 16),
            Text(_done!, key: const ValueKey('download-result')),
          ],
        ],
      ),
    );
  }
}
