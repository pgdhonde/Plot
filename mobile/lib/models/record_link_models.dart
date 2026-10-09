class RecordLinkModel {
  const RecordLinkModel({
    required this.id,
    required this.fromRecord,
    required this.toRecord,
    required this.relationship,
  });

  final String id;
  final String fromRecord;
  final String toRecord;
  final String relationship;

  factory RecordLinkModel.fromJson(
    Map<String, dynamic> json,
  ) {
    return RecordLinkModel(
      id: json['id'] as String,
      fromRecord:
          json['from_record'] as String,
      toRecord:
          json['to_record'] as String,
      relationship:
          json['relationship'] as String,
    );
  }

  String otherRecordId(
    String currentRecordId,
  ) {
    if (fromRecord == currentRecordId) {
      return toRecord;
    }

    return fromRecord;
  }

  bool isOutgoing(
    String currentRecordId,
  ) {
    return fromRecord == currentRecordId;
  }
}


class LinkCandidate {
  const LinkCandidate({
    required this.id,
    required this.category,
    required this.subtype,
    required this.title,
  });

  final String id;
  final String category;
  final String subtype;
  final String title;

  factory LinkCandidate.fromJson(
    Map<String, dynamic> json,
  ) {
    return LinkCandidate(
      id: json['id'] as String,
      category:
          (json['category'] ?? '') as String,
      subtype:
          (json['subtype_meta'] ?? '')
              as String,
      title:
          (json['title_meta'] ?? '')
              as String,
    );
  }
}