/// A guided plan template ("Sell", "Rent", "If something happens"…).
class FlowBlueprint {
  const FlowBlueprint({
    required this.id,
    required this.title,
    required this.description,
    required this.steps,
  });

  final String id;
  final String title;
  final String description;
  final List<FlowStepDef> steps;

  factory FlowBlueprint.fromJson(Map<String, dynamic> j) => FlowBlueprint(
        id: j['id'] as String,
        title: j['title'] as String,
        description: j['description'] as String,
        steps: [
          for (final s in j['steps'] as List)
            FlowStepDef.fromJson(s as Map<String, dynamic>),
        ],
      );
}

class FlowStepDef {
  const FlowStepDef({
    required this.title,
    required this.guidance,
    required this.documents,
    required this.people,
  });

  final String title;
  final String guidance;
  final List<String> documents;
  final List<String> people;

  factory FlowStepDef.fromJson(Map<String, dynamic> j) => FlowStepDef(
        title: j['title'] as String,
        guidance: j['guidance'] as String,
        documents: List<String>.from(j['documents'] as List),
        people: List<String>.from(j['people'] as List),
      );
}

/// Progress on one step. [outcome] and [person] are decrypted on device.
class FlowStepState {
  const FlowStepState({
    required this.index,
    required this.status,
    required this.date,
    required this.outcome,
    required this.person,
  });

  final int index;
  final String status; // Pending | InProgress | Completed
  final DateTime? date;
  final String outcome;
  final String person;

  bool get done => status == 'Completed';
}

/// A plan the family has started on a record.
class FlowRunItem {
  const FlowRunItem({
    required this.id,
    required this.recordId,
    required this.variant,
    required this.title,
    required this.authority,
    required this.authorityNote,
    required this.steps,
  });

  final String id;
  final String recordId;
  final String variant;
  final String title;
  final bool authority;
  final String authorityNote;
  final List<FlowStepState> steps;

  int get completed => steps.where((s) => s.done).length;
  bool get finished => completed == steps.length;

  /// Index of the next step to do, or null when finished.
  int? get currentStep {
    for (final s in steps) {
      if (!s.done) return s.index;
    }
    return null;
  }
}

/// Steps from this index on need recorded authority (mirrors the backend).
const flowAuthorityGateStep = 2;
