import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/file_previews.dart';
import '../core/platform.dart';
import '../models/attachment_models.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'attachment_picker.dart';
import 'attachment_view.dart';
import 'picked_upload.dart';
import 'voice_note.dart';

export 'attachment_view.dart' show clearOpenedAttachments;

/// Encrypted files attached to a record (bills, deeds, photos).
class AttachmentsSection extends StatefulWidget {
  const AttachmentsSection({super.key, required this.record});

  final Record record;

  @override
  State<AttachmentsSection> createState() => _AttachmentsSectionState();
}

class _AttachmentsSectionState extends State<AttachmentsSection> {
  bool _loading = true;
  bool _uploading = false;
  List<AttachmentItem> _items = [];

  @override
  void initState() {
    super.initState();
    clearOpenedAttachments();
    _load();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _load() async {
    try {
      final items =
          await context.read<AppState>().loadAttachments(widget.record.id);
      if (mounted) setState(() => _items = items);
    } catch (_) {
      _toast('Could not load attachments');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    unawaited(_loadPreviews());
  }

  /// The file whose preview is being made.
  String? _previewing;
  bool _previewsRunning = false;

  /// Makes previews of small photos and PDFs, one at a time, newest first:
  /// each file is downloaded, opened and drawn small on this device, in
  /// memory only ([FilePreviews]).
  Future<void> _loadPreviews() async {
    if (_previewsRunning || !mounted) return;
    _previewsRunning = true;
    final state = context.read<AppState>();
    try {
      while (mounted) {
        final next = _items
            .where((i) =>
                FilePreviews.canPreview(i) && !FilePreviews.tried(i.id))
            .firstOrNull;
        if (next == null) break;
        setState(() => _previewing = next.id);
        Uint8List? png;
        try {
          png = await FilePreviews.make(
              next, await state.downloadAttachment(next));
        } catch (_) {
          png = null; // shows the type tile
        }
        FilePreviews.put(next.id, png);
      }
    } finally {
      _previewsRunning = false;
      if (mounted) setState(() => _previewing = null);
    }
  }

  Future<void> _add() async {
    final picked = await pickAttachment(context,
        title: 'Attach a file',
        maxBytes: attachMaxBytesFor(
            context.read<AppState>(), widget.record.category));
    if (picked == null || !mounted) return;
    await _upload(picked);
  }

  Future<void> _recordVoice() async {
    final note = await recordVoiceNote(context);
    if (note == null || !mounted) return;
    await _upload(note);
  }

  /// Encrypts [picked] on this device and attaches it.
  Future<void> _upload(PickedAttachment picked) async {
    setState(() {
      _uploading = true;
      _progress = null;
    });
    try {
      final state = context.read<AppState>();
      final added = await uploadPicked(
        state,
        recordId: widget.record.id,
        category: widget.record.category,
        picked: picked,
        onProgress: (done) {
          if (mounted) setState(() => _progress = done);
        },
      );
      if (mounted) setState(() => _items = [added, ..._items]);
      unawaited(_loadPreviews());
      // New files go to everyone the record is shared with (ADR-013).
      if (state.lastFileShareProblem case final problem?) _toast(problem);
    } on FileTooLargeHere catch (e) {
      _toast(e.toString());
    } catch (_) {
      _toast('Could not attach the file');
    } finally {
      await picked.discard();
      if (mounted) {
        setState(() {
          _uploading = false;
          _progress = null;
        });
      }
    }
  }

  /// Upload or download progress of a chunked file, 0–1 (ADR-023).
  double? _progress;

  Future<void> _open(AttachmentItem item) async {
    // The website can't show PDFs; the owner may download one after a
    // warning (ADR-020 amendment 1).
    if (AppPlatform.isWeb && item.isPdf && !await confirmPdfDownload(context)) {
      return;
    }
    if (!mounted) return;
    try {
      final state = context.read<AppState>();
      // A large chunked file for another app on the phone goes straight to
      // a private file, chunk by chunk, and opens only once every chunk
      // checked out (ADR-023).
      if (item.isStream &&
          !AppPlatform.isWeb &&
          !item.isAudio &&
          !item.isImage &&
          !item.isText) {
        setState(() => _opening = item.id);
        final opened = await openStreamOutsideTijori(
          name: item.name,
          mimeType: item.mimeType,
          download: (sink) => state.downloadStreamAttachment(item, sink,
              onProgress: (done) {
            if (mounted) setState(() => _progress = done);
          }),
        );
        if (!opened) _toast('No app found to open this file');
        return;
      }
      final bytes = await state.downloadAttachment(item);
      if (!mounted) return;
      if (item.isAudio) {
        await playVoiceNote(context, title: item.name, bytes: bytes);
        return;
      }
      if (item.isImage) {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => _ImageViewer(title: item.name, bytes: bytes),
        ));
        return;
      }
      if (item.isText) {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => TextFilePage(title: item.name, bytes: bytes),
        ));
        return;
      }
      // PDFs and Office files open in the phone's own apps; on the web they
      // download (ADR-020 and its amendment 1).
      if (AppPlatform.isWeb && !item.isOffice && !item.isPdf) {
        _toast('Could not open the file');
        return;
      }
      final opened = await openOutsideTijori(
          name: item.name, mimeType: item.mimeType, bytes: bytes);
      if (!opened) _toast('No app found to open this file');
    } catch (_) {
      _toast('Could not open the file');
    } finally {
      if (mounted && _opening == item.id) {
        setState(() {
          _opening = null;
          _progress = null;
        });
      }
    }
  }

  /// The chunked file being downloaded to open (ADR-023).
  String? _opening;

  Future<void> _delete(AttachmentItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete attachment?'),
        content:
            Text('"${item.name}" will be removed for everyone in the family.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().deleteAttachment(item.id);
      FilePreviews.forget(item.id);
      if (mounted) {
        setState(() => _items = _items.where((i) => i.id != item.id).toList());
      }
    } catch (_) {
      _toast('Could not delete the file');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Documents, photos & voice notes',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: 'Record a voice note',
              onPressed: _uploading ? null : _recordVoice,
              icon: const Icon(Icons.mic_none),
            ),
            TextButton.icon(
              onPressed: _uploading ? null : _add,
              icon: _uploading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.attach_file),
              label: Text(!_uploading
                  ? 'Attach'
                  : _progress == null
                      ? 'Encrypting…'
                      : 'Uploading ${(_progress! * 100).round()}%'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_items.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Attach bills, papers or photos, or record a voice note. '
                'They are encrypted on this device before upload.',
                style: TextStyle(color: TijoriTheme.muted),
              ),
            ),
          )
        else
          LayoutBuilder(builder: (context, box) {
            final columns = box.maxWidth >= 900
                ? 4
                : box.maxWidth >= 600
                    ? 3
                    : 2;
            const gap = 10.0;
            final width = (box.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final item in _items)
                  SizedBox(
                    width: width,
                    child: FileCard(
                      key: ValueKey('file-card-${item.id}'),
                      item: item,
                      preview: FilePreviews.get(item.id),
                      loadingPreview: _previewing == item.id ||
                          (FilePreviews.canPreview(item) &&
                              !FilePreviews.tried(item.id)),
                      openingProgress: _opening == item.id
                          ? (_progress ?? -1)
                          : null,
                      onOpen: () => _open(item),
                      onDelete: () => _delete(item),
                    ),
                  ),
              ],
            );
          }),
      ],
    );
  }
}

/// One file in the grid: a preview (or a coloured type tile) on top, the
/// name, size and date underneath, and a menu with Delete.
class FileCard extends StatelessWidget {
  const FileCard({
    super.key,
    required this.item,
    required this.onOpen,
    required this.onDelete,
    this.preview,
    this.loadingPreview = false,
    this.openingProgress,
  });

  final AttachmentItem item;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  /// A PNG made on this device ([FilePreviews]), or null for a type tile.
  final Uint8List? preview;
  final bool loadingPreview;

  /// Set while the file is being opened: 0–1, or -1 before progress is known.
  final double? openingProgress;

  static ({Color color, String label}) typeOf(AttachmentItem item) {
    if (item.isAudio) {
      return (color: const Color(0xFF7C4DFF), label: 'VOICE');
    }
    if (item.isImage) return (color: const Color(0xFF00897B), label: 'PHOTO');
    if (item.isPdf) return (color: const Color(0xFFD93025), label: 'PDF');
    return switch (item.mimeType) {
      wordMime => (color: const Color(0xFF1A73E8), label: 'WORD'),
      excelMime => (color: const Color(0xFF188038), label: 'EXCEL'),
      powerPointMime => (color: const Color(0xFFE8710A), label: 'SLIDES'),
      'text/csv' => (color: const Color(0xFF188038), label: 'CSV'),
      'text/plain' => (color: const Color(0xFF5F6368), label: 'TEXT'),
      _ => (color: const Color(0xFF5F6368), label: 'FILE'),
    };
  }

  static String dateLabel(DateTime when, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final local = when.toLocal();
    if (local.year == today.year &&
        local.month == today.month &&
        local.day == today.day) {
      return 'today';
    }
    return DateFormat(local.year == today.year ? 'd MMM' : 'd MMM y')
        .format(local);
  }

  @override
  Widget build(BuildContext context) {
    final type = typeOf(item);
    final opening = openingProgress;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: opening == null ? onOpen : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (preview != null)
                    Image.memory(
                      preview!,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      gaplessPlayback: true,
                      semanticLabel: 'Preview of ${item.name}',
                    )
                  else
                    _TypeTile(
                      color: type.color,
                      icon: attachmentIcon(item.mimeType),
                      label: type.label,
                      large: !FilePreviews.canPreview(item) &&
                          (item.isImage || item.isPdf),
                    ),
                  if (loadingPreview && preview == null)
                    const Positioned(
                      right: 8,
                      bottom: 8,
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  if (opening != null)
                    ColoredBox(
                      color: Colors.black45,
                      child: Center(
                        child: Text(
                          opening < 0
                              ? 'Opening…'
                              : 'Opening ${(opening * 100).round()}%',
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 0, 8),
              child: Row(
                children: [
                  Icon(attachmentIcon(item.mimeType),
                      size: 18, color: type.color),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 13)),
                        Text(
                          '${item.kind == 'bill' ? 'Bill · ' : ''}'
                          '${item.sizeLabel} · ${dateLabel(item.createdAt)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11.5, color: TijoriTheme.muted),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_vert, size: 20),
                    onSelected: (v) {
                      if (v == 'delete') onDelete();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.delete_outline),
                          title: Text('Delete'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A coloured tile with the file type, for files without a preview.
class _TypeTile extends StatelessWidget {
  const _TypeTile({
    required this.color,
    required this.icon,
    required this.label,
    required this.large,
  });

  final Color color;
  final IconData icon;
  final String label;

  /// A photo or PDF too large to preview: says so with a download mark.
  final bool large;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: color.withValues(alpha: 0.10),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(large ? Icons.download_for_offline_outlined : icon,
                size: 40, color: color),
            const SizedBox(height: 4),
            Text(label,
                style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _ImageViewer extends StatelessWidget {
  const _ImageViewer({required this.title, required this.bytes});

  final String title;
  final List<int> bytes;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(title, overflow: TextOverflow.ellipsis),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(child: Image.memory(Uint8List.fromList(bytes))),
      ),
    );
  }
}
