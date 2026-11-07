/// An attachment as listed for a record. [name] is decrypted on this device.
class AttachmentItem {
  const AttachmentItem({
    required this.id,
    required this.recordId,
    required this.name,
    required this.kind,
    required this.mimeType,
    required this.sizeBytes,
    required this.createdAt,
    this.nameWrappedDek = '',
    this.contentWrappedDek = '',
  });

  final String id;
  final String recordId;
  final String name;
  final String kind;
  final String mimeType;
  final int sizeBytes;
  final DateTime createdAt;

  /// The file's keys wrapped to this user, so the owner's device can share
  /// it without downloading it (ADR-013).
  final String nameWrappedDek;
  final String contentWrappedDek;

  bool get isImage => mimeType.startsWith('image/');

  /// A voice note recorded in the app.
  bool get isAudio => mimeType.startsWith('audio/');

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / 1024).ceil()} KB';
  }
}

/// MIME type from a file name; null when the type can't be attached.
String? attachmentMimeType(String fileName) {
  final ext = fileName.split('.').last.toLowerCase();
  return const {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'heic': 'image/heic',
    'pdf': 'application/pdf',
    'm4a': 'audio/mp4',
  }[ext];
}

const attachmentMaxBytes = 10 * 1024 * 1024;
