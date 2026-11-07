import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../core/screen_security.dart';
import '../models/attachment_models.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'voice_note.dart';

/// Files someone shared with me on their record (ADR-013): read-only, and
/// opened only inside Tijori — no other app, no saving, no screenshots.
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
                    leading: Icon(
                      item.isAudio
                          ? Icons.graphic_eq
                          : item.isImage
                              ? Icons.image_outlined
                              : Icons.picture_as_pdf_outlined,
                    ),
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
/// written to a shared folder or handed to another app.
Future<void> openSharedFile(BuildContext context, AttachmentItem item) async {
  final messenger = ScaffoldMessenger.of(context);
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
            : _PdfPages(bytes: bytes),
      ),
    );
  }
}

/// A PDF drawn page by page on this device.
class _PdfPages extends StatefulWidget {
  const _PdfPages({required this.bytes});

  final Uint8List bytes;

  @override
  State<_PdfPages> createState() => _PdfPagesState();
}

class _PdfPagesState extends State<_PdfPages> {
  final List<PdfRaster> _pages = [];
  bool _done = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    Printing.raster(widget.bytes, dpi: 144).listen(
      (page) {
        if (mounted) setState(() => _pages.add(page));
      },
      onError: (_) {
        if (mounted) setState(() => _failed = true);
      },
      onDone: () {
        if (mounted) setState(() => _done = true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_failed && _pages.isEmpty) {
      return const Center(
        child: Text("This PDF can't be shown.",
            style: TextStyle(color: Colors.white70)),
      );
    }
    if (_pages.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return InteractiveViewer(
      maxScale: 5,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _pages.length + (_done ? 0 : 1),
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (_, i) => i == _pages.length
            ? const Center(child: CircularProgressIndicator())
            : Image(
                image: PdfRasterImage(_pages[i]),
                fit: BoxFit.contain,
              ),
      ),
    );
  }
}
