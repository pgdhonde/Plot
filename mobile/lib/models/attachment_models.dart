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

  /// Word, Excel or PowerPoint (ADR-020).
  bool get isOffice => isOfficeMime(mimeType);

  /// CSV or plain text (ADR-020).
  bool get isText => isTextMime(mimeType);

  /// A PDF. On the web, owners download it after a warning (ADR-020
  /// amendment 1).
  bool get isPdf => mimeType == 'application/pdf';

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / 1024).ceil()} KB';
  }
}

const wordMime =
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
const excelMime =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const powerPointMime =
    'application/vnd.openxmlformats-officedocument.presentationml.presentation';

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
    // ADR-020
    'docx': wordMime,
    'xlsx': excelMime,
    'pptx': powerPointMime,
    'csv': 'text/csv',
    'txt': 'text/plain',
  }[ext];
}

/// Word, Excel or PowerPoint: Tijori can't show these itself (ADR-020).
bool isOfficeMime(String mimeType) =>
    mimeType == wordMime || mimeType == excelMime || mimeType == powerPointMime;

/// CSV and plain text, shown inside Tijori (ADR-020).
bool isTextMime(String mimeType) =>
    mimeType == 'text/csv' || mimeType == 'text/plain';

/// "Word", "Excel" or "PowerPoint" for an Office file, else null.
String? officeKind(String mimeType) => switch (mimeType) {
      wordMime => 'Word',
      excelMime => 'Excel',
      powerPointMime => 'PowerPoint',
      _ => null,
    };

const attachmentMaxBytes = 10 * 1024 * 1024;
