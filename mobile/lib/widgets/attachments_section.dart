import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/platform.dart';
import '../models/attachment_models.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'attachment_picker.dart';
import 'attachment_view.dart';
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
  }

  Future<void> _add() async {
    final picked = await pickAttachment(context, title: 'Attach a file');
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
    setState(() => _uploading = true);
    try {
      final state = context.read<AppState>();
      final item = await state.uploadAttachment(
        recordId: widget.record.id,
        bytes: picked.bytes,
        fileName: picked.name,
        mimeType: picked.mimeType,
        kind: picked.kind,
      );
      if (mounted) setState(() => _items = [item, ..._items]);
      // New files go to everyone the record is shared with (ADR-013).
      if (state.lastFileShareProblem case final problem?) _toast(problem);
    } catch (_) {
      _toast('Could not attach the file');
    } finally {
      await picked.discard();
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _open(AttachmentItem item) async {
    // The website can't show PDFs; the owner may download one after a
    // warning (ADR-020 amendment 1).
    if (AppPlatform.isWeb && item.isPdf && !await confirmPdfDownload(context)) {
      return;
    }
    if (!mounted) return;
    try {
      final bytes = await context.read<AppState>().downloadAttachment(item);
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
    }
  }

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
              label: Text(_uploading ? 'Encrypting…' : 'Attach'),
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
          Card(
            child: Column(
              children: [
                for (final item in _items)
                  ListTile(
                    leading: Icon(attachmentIcon(item.mimeType)),
                    title: Text(item.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${switch (item.kind) {
                        'bill' => 'Bill · ',
                        'audio' => 'Voice note · ',
                        _ => '',
                      }}${item.sizeLabel}',
                    ),
                    onTap: () => _open(item),
                    trailing: IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(item),
                    ),
                  ),
              ],
            ),
          ),
      ],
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
