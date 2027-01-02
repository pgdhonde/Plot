import '../core/stream_cipher.dart';
import '../models/attachment_models.dart';
import '../state/app_state.dart';
import 'attachment_picker.dart';

/// A file over 10 MB that can't go up in chunks here: the server doesn't
/// take chunked files for this record (ADR-023).
class FileTooLargeHere implements Exception {
  const FileTooLargeHere();

  @override
  String toString() => 'Files must be 10 MB or smaller';
}

/// The largest file to offer for a record in [category]: 200 MB where files
/// go up in chunks (ADR-023), 10 MB otherwise.
int attachMaxBytesFor(AppState state, String category) =>
    state.streamFilesFor(category) ? streamFileMaxBytes : attachmentMaxBytes;

/// Encrypts [picked] on this device and attaches it to [recordId], the one
/// way every screen adds a picked file: in chunks where they're on for
/// [category], otherwise whole. When the server refuses chunks, a file of
/// 10 MB or less still goes up whole; a larger one throws [FileTooLargeHere].
/// [kind] overrides the picked file's own kind (e.g. "bill").
Future<AttachmentItem> uploadPicked(
  AppState state, {
  required String recordId,
  required String category,
  required PickedAttachment picked,
  String? kind,
  void Function(double done)? onProgress,
  void Function(int seconds)? onRetry,
}) async {
  if (state.streamFilesFor(category)) {
    try {
      return await state.uploadStreamAttachment(
        recordId: recordId,
        size: picked.size,
        open: picked.openStream,
        fileName: picked.name,
        mimeType: picked.mimeType,
        kind: kind ?? picked.kind,
        onProgress: onProgress,
        onRetry: onRetry,
      );
    } on StreamFilesUnavailable {
      if (picked.isLarge) throw const FileTooLargeHere();
    }
  }
  return state.uploadAttachment(
    recordId: recordId,
    bytes: picked.bytes,
    fileName: picked.name,
    mimeType: picked.mimeType,
    kind: kind ?? picked.kind,
  );
}
