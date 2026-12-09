import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/screen_security.dart';
import '../models/attachment_models.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'attachment_view.dart';
import 'pdf_pages.dart';
import 'voice_note.dart';

/// Files someone shared with me on their record (ADR-013): read-only, and
/// opened only inside Tijori — no other app, no saving, no screenshots.
/// Word, Excel and PowerPoint files are the exception: they open in another
/// app after a warning (ADR-020).
class SharedFilesSection extends StatefulWidget {
  const SharedFilesSection({
    super.key,
    required this.recordId,
    this.record,
    this.sharedBy = '',
  });

  final String recordId;

  /// The record, when already loaded (saves fetching it for its owner).
  final Record? record;

  /// Who shared it, for the empty message.
  final String sharedBy;

  @override
  State<SharedFilesSection> createState() => _SharedFilesSectionState();
}

class _SharedFilesSectionState extends State<SharedFilesSection> {
  List<AttachmentItem>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await context
          .read<AppState>()
          .loadAttachments(widget.recordId, record: widget.record);
      if (mounted) setState(() => _items = items);
    } catch (_) {
      // Nothing shared (or no longer shared): show the empty message.
      if (mounted) setState(() => _items = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final who = widget.sharedBy.isEmpty ? 'the owner' : widget.sharedBy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Shared files',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 2),
        const Text(
          'View only, inside Tijori.',
          style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
        ),
        const SizedBox(height: 8),
        if (items == null)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (items.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No files on this record were shared with you. Ask $who if '
                'you need one.',
                style: const TextStyle(color: TijoriTheme.muted),
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (final item in items)
                  ListTile(
                    leading: Icon(attachmentIcon(item.mimeType)),
                    title: Text(item.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${item.isAudio ? 'Voice note · ' : ''}${item.sizeLabel}',
                    ),
                    trailing: const Icon(Icons.visibility_outlined,
                        color: TijoriTheme.muted),
                    onTap: () => openSharedFile(context, item),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Decrypts [item] on this device and shows it inside Tijori. Nothing is
/// written to a shared folder or handed to another app, except Word, Excel
/// and PowerPoint files, after a warning (ADR-020).
Future<void> openSharedFile(BuildContext context, AttachmentItem item) async {
  final messenger = ScaffoldMessenger.of(context);
  if (item.isOffice && !await confirmOpenOutside(context)) return;
  if (!context.mounted) return;
  final Uint8List bytes;
  try {
    bytes = await context.read<AppState>().downloadAttachment(item);
  } catch (_) {
    messenger
        .showSnackBar(const SnackBar(content: Text('Could not open the file')));
    return;
  }
  if (!context.mounted) return;
  if (item.isAudio) {
    await playVoiceNote(context, title: item.name, bytes: bytes);
    return;
  }
  if (item.isOffice) {
    var opened = false;
    try {
      opened = await openOutsideTijori(
          name: item.name, mimeType: item.mimeType, bytes: bytes);
    } catch (_) {}
    if (!opened) {
      messenger.showSnackBar(
          const SnackBar(content: Text('No app found to open this file')));
    }
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => SharedFileViewer(item: item, bytes: bytes),
  ));
}

/// A shared photo or PDF, view only. Screenshots are blocked (ADR-009).
class SharedFileViewer extends StatelessWidget {
  const SharedFileViewer({super.key, required this.item, required this.bytes});

  final AttachmentItem item;
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    return SecureContent(
      screenshotWarning: "Screenshots of shared files aren't safe. Delete it "
          'from your photos.',
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: Text(item.name, overflow: TextOverflow.ellipsis),
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
        ),
        body: item.isImage
            ? InteractiveViewer(
                maxScale: 6,
                child: Center(child: Image.memory(bytes)),
              )
            : item.isText
                ? TextFileView(bytes: bytes, dark: true)
                : PdfPages(bytes: bytes),
      ),
    );
  }
}
