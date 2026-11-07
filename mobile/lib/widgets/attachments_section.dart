import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../models/attachment_models.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'attachment_picker.dart';
import 'voice_note.dart';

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
      // PDFs open in the system viewer, which needs a file. The decrypted
      // copy lives in a private temp folder and is wiped on the next visit.
      final file = await _openedFile(item.name);
      await file.writeAsBytes(bytes, flush: true);
      final result = await OpenFilex.open(file.path, type: item.mimeType);
      if (result.type != ResultType.done) {
        _toast('No app found to open this file');
      }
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

Future<Directory> _openedDir() async {
  final temp = await getTemporaryDirectory();
  return Directory('${temp.path}${Platform.pathSeparator}tijori_opened');
}

Future<File> _openedFile(String name) async {
  final dir = await _openedDir();
  await dir.create(recursive: true);
  final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
  return File('${dir.path}${Platform.pathSeparator}$safe');
}

/// Deletes decrypted copies made for the system viewer.
Future<void> clearOpenedAttachments() async {
  try {
    final dir = await _openedDir();
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (_) {
    // Best effort.
  }
}
