/// Messages and rights requests to Tijori (ADR-017 slice 2). Readable by
/// Tijori's team by design; the app says so before anything is sent.
library;

/// Shown on every form that writes to Tijori.
const supportReadableWarning =
    "Tijori's team can read this message. Don't include passwords, keys or "
    'copies of documents.';

/// The response time the Privacy Policy promises for grievances.
const grievanceResponseNote =
    'We resolve grievances within one month of receiving them.';

/// The Grievance Officer named in the Privacy Policy.
const grievanceOfficerName = 'Prashant Dhonde';
const grievanceOfficerEmail = 'founder@tijori.ai';

const supportKinds = {
  'general': 'General question',
  'privacy': 'Privacy concern',
  'grievance': 'Formal grievance',
  'partner': 'Problem with a firm',
};

const rightsLabels = {
  'access': 'Access your data',
  'correction': 'Correct your data',
  'erasure': 'Erase your data',
  'nomination': 'Nominate someone',
};

String supportStatusLabel(String status) => switch (status) {
      'sent' => 'Sent',
      'received' => 'Received',
      'responded' => 'Responded',
      'resolved' => 'Resolved',
      _ => status,
    };

class SupportMessage {
  const SupportMessage(
      {required this.fromTijori, required this.body, required this.at});

  final bool fromTijori;
  final String body;
  final DateTime at;

  factory SupportMessage.fromJson(Map<String, dynamic> json) => SupportMessage(
        fromTijori: json['sender'] == 'tijori',
        body: json['body'] as String,
        at: DateTime.parse(json['created_at'] as String),
      );
}

class SupportThread {
  const SupportThread({
    required this.id,
    required this.reference,
    required this.kind,
    required this.subject,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.partnerName,
    this.messages = const [],
  });

  final String id;

  /// MSG-xxxxxx
  final String reference;
  final String kind;
  final String subject;
  final String status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? partnerName;
  final List<SupportMessage> messages;

  bool get isOpen => status != 'resolved';
  bool get hasReply => status == 'responded';
  String get kindLabel => supportKinds[kind] ?? kind;

  factory SupportThread.fromJson(Map<String, dynamic> json) => SupportThread(
        id: json['id'] as String,
        reference: json['reference'] as String,
        kind: json['kind'] as String,
        subject: json['subject'] as String,
        status: json['status'] as String,
        createdAt: DateTime.parse(json['created_at'] as String),
        updatedAt: DateTime.parse(json['updated_at'] as String),
        partnerName: json['partner_name'] as String?,
        messages: [
          for (final m in (json['messages'] as List? ?? const []))
            SupportMessage.fromJson(m as Map<String, dynamic>),
        ],
      );
}

class RightsRequest {
  const RightsRequest({
    required this.id,
    required this.reference,
    required this.right,
    required this.details,
    required this.status,
    required this.response,
    required this.createdAt,
  });

  final String id;

  /// DP-xxxxxx
  final String reference;
  final String right;
  final String details;
  final String status;
  final String response;
  final DateTime createdAt;

  String get rightLabel => rightsLabels[right] ?? right;

  factory RightsRequest.fromJson(Map<String, dynamic> json) => RightsRequest(
        id: json['id'] as String,
        reference: json['reference'] as String,
        right: json['right'] as String,
        details: json['details'] as String,
        status: json['status'] as String,
        response: (json['response'] ?? '') as String,
        createdAt: DateTime.parse(json['created_at'] as String),
      );
}
