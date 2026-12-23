import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/bill_parser.dart';
import '../core/connected_information_registry.dart';
import '../core/features.dart';
import '../core/record_whose.dart';
import '../core/property_document_parser.dart';
import '../core/readiness.dart';
import '../core/secret_guard.dart';
import '../core/text_recognition_service.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/picked_upload.dart';
import '../widgets/attachment_view.dart';
import '../widgets/document_scan_card.dart';
import '../widgets/guided_form.dart';
import '../widgets/record_form.dart';
import '../widgets/share_widgets.dart' show offerShareAfterAdd;
import '../widgets/typed_record_form.dart';
import '../widgets/voice_note.dart';

/// Add a record. Field values are encrypted on-device before upload.
/// Pops with the new [Record] once saved.
class AddRecordScreen extends StatefulWidget {
  const AddRecordScreen({
    super.key,
    required this.category,
    this.initialSubtype,
    this.belongsTo,
    this.prefill = const {},
    this.document,
    this.documentKind = 'document',
  });

  final Category category;

  /// Values read from a document (the sorter); each is marked "please check".
  final Map<String, String> prefill;

  /// A document to attach, encrypted, when the record is saved.
  final PickedAttachment? document;

  /// How [document] is labelled ("document" or "bill").
  final String documentKind;

  /// Type to start with (e.g. Health for "Parents' health insurance").
  final String? initialSubtype;

  /// Whose it is, when known (e.g. Parents).
  final String? belongsTo;

  @override
  State<AddRecordScreen> createState() => _AddRecordScreenState();
}

class _AddRecordScreenState extends State<AddRecordScreen> {
  // Not pre-set: a silent "House" or "Life" is how wrong kinds get saved.
  // Categories with a single kind use it; the plan or a scan may set it.
  late String? _subtype = widget.category.types.length == 1
      ? widget.category.types.single
      : widget.category.types.contains(widget.initialSubtype)
          ? widget.initialSubtype
          : null;
  bool _typeMissing = false;
  late String _whose = widget.belongsTo ?? whoseOptions.first;
  final _title = TextEditingController();
  final Map<String, TextEditingController> _fields = {};
  bool _saving = false;
  bool _subtypeChosen = false;

  // Document scanning (properties only)
  final _ocr = TextRecognitionService();
  late PickedAttachment? _document = widget.document;
  bool _scanning = false;
  String? _scanMessage;
  final Set<String> _fromDocument = {};

  /// Voice notes and files to attach (encrypted) when the record is saved.
  final List<PickedAttachment> _extras = [];

  /// Guided steps (one question at a time) or all fields on one page.
  /// Scanned documents open on one page: checking read values is easier
  /// with everything visible.
  late bool _guided = widget.prefill.isEmpty && widget.document == null;
  int _step = 0;

  bool get _canScan =>
      propertyScanEnabled && widget.category.id == 'property';

  // ---- The one-page typed form (ADR-014) -----------------------------------

  /// The one-page form with the type's own fields, when this category has
  /// per-type forms.
  bool get _typed =>
      typedFormsEnabled && widget.category.pickableTypes.isNotEmpty;

  /// The chosen type; a category with one type uses it.
  late TypeSpec? _type = _initialType();

  /// Linked record ids, by link field key.
  final Map<String, String?> _links = {};

  /// Levels opened after the essential one.
  int _revealed = 0;

  TypeSpec? _initialType() {
    final types = widget.category.pickableTypes;
    if (types.length == 1) return types.single;
    final wanted = widget.initialSubtype ?? '';
    for (final t in types) {
      if (t.matches(wanted)) return t;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final keys = {
      ...widget.category.allFields,
      for (final t in widget.category.typeSpecs)
        for (final f in t.valueFields) f.key,
    };
    for (final f in keys) {
      final value = widget.prefill[f];
      _fields[f] = TextEditingController(text: value ?? '');
      if (value != null && value.isNotEmpty) _fromDocument.add(f);
    }
    // Read from a document: open the levels holding what was read.
    final type = _type;
    if (type != null) _revealed = revealedFor(type, widget.prefill);
  }

  /// The values to save from the typed form: the chosen type's fields only
  /// (another type's boxes, filled before switching, aren't saved).
  Map<String, String> get _typedValues => {
        for (final f in _type!.valueFields) f.key: _fields[f.key]!.text,
      };

  /// A secret typed into any box, or null.
  String? _secretProblem() {
    final type = _type!;
    for (final f in type.valueFields) {
      final problem = secretProblem(
        _fields[f.key]!.text,
        lastFourOnly: isLastFourField(f),
        cardField: f.key.toLowerCase().contains('card'),
      );
      if (problem != null) return '${f.label}: $problem';
    }
    return null;
  }

  Future<void> _attachFor(String prompt) async {
    final file = await pickAttachment(context,
        title: 'Attach: $prompt',
        maxBytes: attachMaxBytesFor(
            context.read<AppState>(), widget.category.id));
    if (file != null && mounted) setState(() => _extras.add(file));
  }

  /// Creates the links chosen in link fields; returns how many failed.
  Future<int> _saveLinks(AppState state, String recordId) async {
    var failed = 0;
    for (final f in _type!.allFields) {
      final target = _links[f.key];
      if (!f.isLink || target == null) continue;
      try {
        await state.createRecordLink(
          recordId: recordId,
          targetRecordId: target,
          relationship: f.linkName,
        );
      } catch (_) {
        failed++;
      }
    }
    return failed;
  }

  @override
  void dispose() {
    _title.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    _document?.discard();
    for (final extra in _extras) {
      extra.discard();
    }
    super.dispose();
  }

  Future<void> _recordVoice() async {
    final note = await recordVoiceNote(context);
    if (note != null && mounted) setState(() => _extras.add(note));
  }

  Future<void> _attachFile() async {
    final file = await pickAttachment(context,
        title: 'Attach a file',
        maxBytes: attachMaxBytesFor(
            context.read<AppState>(), widget.category.id));
    if (file != null && mounted) setState(() => _extras.add(file));
  }

  Future<void> _removeExtra(PickedAttachment extra) async {
    await extra.discard();
    if (mounted) setState(() => _extras.remove(extra));
  }

  Future<void> _scanDocument() async {
    final picked =
        await pickAttachment(context,
            title: 'Scan a property document', forScanning: true);
    if (picked == null || !mounted) return;
    await _document?.discard();
    setState(() {
      _document = picked;
      _scanning = true;
      _scanMessage = null;
      _fromDocument.clear();
    });

    String message;
    try {
      if (!picked.isImage || picked.path == null) {
        message = "PDF attached. Reading PDFs isn't supported yet — "
            'please type the details.';
      } else if (!_ocr.isSupported) {
        message = 'Document attached. Automatic reading works on Android, '
            'iOS and Windows — please type the details here.';
      } else {
        final text = await _ocr.recognize(picked.path!);
        final scan = PropertyDocumentParser().parse(text);
        final values = scan.valuesFor(widget.category.allFields);
        for (final entry in values.entries) {
          final controller = _fields[entry.key]!;
          if (controller.text.trim().isEmpty) {
            controller.text = entry.value;
            _fromDocument.add(entry.key);
          }
        }
        final subtype = scan.subtype;
        if (!_subtypeChosen &&
            subtype != null &&
            widget.category.types.contains(subtype)) {
          _subtype = subtype;
        }
        message = _fromDocument.isEmpty
            ? "Couldn't read property details from this document. It is "
                'still attached — please type the details.'
            : 'Filled ${_fromDocument.length} details from the document. '
                'Please check them before saving.';
        final billSection = _billSectionFor(BillParser().parse(text).kind);
        if (billSection != null) {
          message = '$message\n\nThis looks like a bill, which has little '
              'about the property itself. To save its consumer number, '
              'amount and due date, save this property first, then open it '
              'and scan the bill under "$billSection".';
        }
      }
    } catch (_) {
      message = "Couldn't read this document. It is still attached — "
          'please type the details.';
    }
    if (mounted) {
      setState(() {
        _scanning = false;
        _scanMessage = message;
      });
    }
  }

  /// The property's connected-information section that reads this kind of
  /// bill, or null if it is not a utility or society bill.
  String? _billSectionFor(BillKind kind) => switch (kind) {
        BillKind.electricity ||
        BillKind.gas ||
        BillKind.water =>
          'Electricity, gas & water bills',
        BillKind.maintenance => 'Society & maintenance bills',
        BillKind.propertyTax || BillKind.unknown => null,
      };

  Future<void> _removeDocument() async {
    await _document?.discard();
    setState(() {
      _document = null;
      _scanMessage = null;
      _fromDocument.clear();
    });
  }

  Future<void> _save() async {
    if (_typed) {
      if (_type == null) {
        setState(() => _typeMissing = true);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Choose what kind it is first'),
        ));
        return;
      }
      final problem = _secretProblem();
      if (problem != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
    } else if (_subtype == null && widget.category.types.isNotEmpty) {
      setState(() {
        _typeMissing = true;
        if (_guided) _step = 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Choose what kind it is first'),
      ));
      return;
    }
    setState(() => _saving = true);
    final state = context.read<AppState>();
    try {
      final values = _typed
          ? _typedValues
          : {for (final e in _fields.entries) e.key: e.value.text};
      final record = await state.createRecord(
        categoryId: widget.category.id,
        subtype: _typed ? _type!.label : (_subtype ?? ''),
        title: _title.text.trim(),
        fieldValues: {
          ...values,
          // Encrypted like every other detail.
          if (_whose != whoseOptions.first) belongsToField: _whose,
        },
      );
      if (_typed) {
        final failedLinks = await _saveLinks(state, record.id);
        if (failedLinks > 0 && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Saved, but a linked record could not be '
                  'linked. Link it from the record page.')));
        }
      }
      final document = _document;
      if (document != null) {
        try {
          await state.uploadAttachment(
            recordId: record.id,
            bytes: document.bytes,
            fileName: document.name,
            mimeType: document.mimeType,
            kind: widget.documentKind,
          );
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Saved, but the document could not be '
                    'attached.')));
          }
        }
      }
      // Voice notes and files added in the form, each encrypted on upload.
      var failed = 0;
      for (final extra in _extras) {
        try {
          await uploadPicked(
            state,
            recordId: record.id,
            category: widget.category.id,
            picked: extra,
          );
        } catch (_) {
          failed++;
        }
      }
      if (failed > 0 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Saved, but $failed of ${_extras.length} voice '
                'notes or files could not be attached. Add them again from '
                'the record’s Documents tab.')));
      }
      if (_guided && !_typed && mounted) {
        final live = _live;
        await showSavedCelebration(
          context,
          name: _recordName,
          score: live.score,
          later: [for (final m in live.missing) m.label],
        );
      }
      if (mounted) {
        await offerDateReminders(
          context,
          record: record,
          fieldValues: _typed
              ? reminderValues(_type!, values)
              : {for (final e in _fields.entries) e.key: e.value.text},
        );
      }
      // New records are private until shared (ADR-011): offer the family.
      if (mounted) await offerShareAfterAdd(context, record);
      if (mounted) Navigator.of(context).pop(record);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Apply lookup results without overwriting anything the user typed,
  /// except normalising the looked-up code itself.
  void _applyLookup(String sourceField, Map<String, String> values) {
    values.forEach((field, value) {
      final controller = _fields[field];
      if (controller == null) return;
      if (field == sourceField || controller.text.trim().isEmpty) {
        controller.text = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: ClassicTheme.build(),
        child: Builder(
            builder: _typed
                ? _buildTyped
                : _guided
                    ? _buildGuided
                    : _buildForm),
      );

  // ---------------------------------------------------------------------------
  // Pieces shared by both views
  // ---------------------------------------------------------------------------

  /// In someone else's family (ADR-011): what happens to what you add here.
  List<Widget> _memberNotice() {
    final family = context.read<AppState>().activeFamily;
    if (family == null || !family.isMember) return const [];
    return [
      Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFEEF4FD),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                "You're adding this to ${family.name}. Only you can see it "
                "until you share it. If you're removed from this family, "
                'records you added here are deleted.',
                style: const TextStyle(height: 1.35),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _documentSection() => [
        if (!_canScan && _document != null) ...[
          Card(
            child: ListTile(
              leading: const Icon(Icons.attach_file),
              title: Text(_document!.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(_fromDocument.isEmpty
                  ? 'Will be attached, encrypted, when you save.'
                  : 'Filled ${_fromDocument.length} details from it — '
                      'please check them. Attached, encrypted, on save.'),
              trailing: IconButton(
                tooltip: "Don't attach",
                icon: const Icon(Icons.close),
                onPressed: _saving ? null : _removeDocument,
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (_canScan) ...[
          DocumentScanCard(
            heading: 'Have a tax bill or sale deed? Scan it to fill this in',
            description: 'The document is read on this device and saved '
                'with the record, encrypted. It never leaves the device '
                'unencrypted.',
            buttonLabel: 'Scan document',
            file: _document,
            scanning: _scanning,
            message: _scanMessage,
            onScan: _saving || _scanning ? null : _scanDocument,
            onRemove: _saving || _scanning ? null : _removeDocument,
          ),
          const SizedBox(height: 16),
        ],
      ];

  Widget _basics() => RecordBasicsCard(
        nameController: _title,
        types: widget.category.types,
        type: _subtype,
        enabled: !_saving,
        typeError: _typeMissing,
        onTypeChanged: (v) => setState(() {
          _subtype = v;
          _subtypeChosen = true;
          _typeMissing = false;
        }),
      );

  Widget _whoseCard() => WhoseCard(
        value: _whose,
        myName: context.read<AppState>().displayName,
        family: familyWhoseChoices(context.read<AppState>().contacts,
            context.read<AppState>().userId ?? ''),
        enabled: !_saving,
        onChanged: (v) => setState(() => _whose = v),
      );

  Map<String, String> get _notes => {
        for (final f in _fromDocument) f: 'From your document — please check',
      };

  Widget _extrasCard() => FormSectionCard(
        title: 'Voice notes & files',
        icon: Icons.mic_none,
        children: [
          const Text(
            'Say it instead of typing, or add documents and photos. '
            'Both are encrypted on this device before upload.',
            style: TextStyle(color: ClassicTheme.muted, fontSize: 12.5),
          ),
          for (final extra in _extras)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(attachmentIcon(extra.mimeType)),
              title: Text(extra.name,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.close),
                onPressed: _saving ? null : () => _removeExtra(extra),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.mic),
                label: const Text('Record voice note'),
                onPressed: _saving ? null : _recordVoice,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.attach_file),
                label: const Text('Attach file'),
                onPressed: _saving ? null : _attachFile,
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
      );

  /// Switches between the guided steps and all fields on one page.
  Widget _viewToggle() => TextButton.icon(
        onPressed: () => setState(() => _guided = !_guided),
        icon: Icon(_guided ? Icons.view_agenda_outlined : Icons.auto_awesome),
        label: Text(_guided ? 'All fields' : 'Guided'),
      );

  // ---------------------------------------------------------------------------
  // The one-page typed form (ADR-014)
  // ---------------------------------------------------------------------------

  Widget _typedBasics() => WideRow(
        left: _typeChooser(),
        right: WhoseDropdownCard(
          value: _whose,
          enabled: !_saving,
          onChanged: (v) => setState(() => _whose = v),
        ),
      );

  Widget _typeChooser() => TypeChooserCard(
        types: [for (final t in widget.category.pickableTypes) t.label],
        selected: _type?.label,
        enabled: !_saving,
        error: _typeMissing,
        onChanged: (label) => setState(() {
          _type =
              widget.category.pickableTypes.firstWhere((t) => t.label == label);
          _subtypeChosen = true;
          _typeMissing = false;
        }),
      );

  Widget _buildTyped(BuildContext context) {
    final category = widget.category;
    final type = _type;
    return Scaffold(
      appBar: AppBar(title: Text('Add ${category.name.toLowerCase()}')),
      bottomNavigationBar: FormSaveBar(
        label: 'Encrypt & save',
        saving: _saving,
        onPressed: _scanning ? null : _save,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          RecordFormHeader(
            icon: ConnectedInformationRegistry.iconForCategory(category.icon),
            title: 'New ${category.name.toLowerCase()} record',
            subtitle: 'Start with the key details. You can add more, and '
                'documents, any time later.',
          ),
          const SizedBox(height: 16),
          ..._memberNotice(),
          ..._documentSection(),
          _typedBasics(),
          if (type == null)
            const Card(
              margin: EdgeInsets.only(bottom: 14),
              child: ListTile(
                leading: Icon(Icons.touch_app_outlined),
                title: Text('Choose what kind it is'),
                subtitle: Text('Its details appear here.'),
              ),
            )
          else
            TypedRecordForm(
              key: ValueKey(type.id),
              type: type,
              controllers: _fields,
              links: _links,
              onLinkChanged: (k, id) => setState(() => _links[k] = id),
              revealed: _revealed,
              onReveal: (n) => setState(() => _revealed = n),
              onAttach: _attachFor,
              onFill: _applyLookup,
              notes: _notes,
              enabled: !_saving,
            ),
          _extrasCard(),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // All fields on one page
  // ---------------------------------------------------------------------------

  Widget _buildForm(BuildContext context) {
    final category = widget.category;
    return Scaffold(
      appBar: AppBar(
        title: Text('Add ${category.name.toLowerCase()}'),
        actions: [_viewToggle()],
      ),
      bottomNavigationBar: FormSaveBar(
        label: 'Encrypt & save',
        saving: _saving,
        onPressed: _scanning ? null : _save,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          RecordFormHeader(
            icon: ConnectedInformationRegistry.iconForCategory(category.icon),
            title: 'New ${category.name.toLowerCase()} record',
            subtitle: 'Fill in only what you remember — you can edit it '
                'and add documents any time later.',
          ),
          const SizedBox(height: 16),
          ..._memberNotice(),
          ..._documentSection(),
          _basics(),
          _whoseCard(),
          RecordFieldSections(
            fields: category.allFields,
            controllers: _fields,
            enabled: !_saving,
            notes: _notes,
            onFill: _applyLookup,
          ),
          _extrasCard(),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Guided: one question per step
  // ---------------------------------------------------------------------------

  late final List<FieldGroup> _groups = groupFields(widget.category.allFields);

  /// Kind & whose, one step per field group, voice notes & files, review.
  int get _stepCount => _groups.length + 3;

  LiveReadiness get _live => LiveReadiness(
        ReadinessEngine(
          categories: [widget.category],
          records: const [],
          links: const [],
        ).checksFor(widget.category.id),
        _fields,
      );

  void _go(int step) {
    FocusScope.of(context).unfocus();
    setState(() => _step = step.clamp(0, _stepCount - 1));
  }

  void _next() {
    if (_step == 0 && _subtype == null && widget.category.types.isNotEmpty) {
      setState(() => _typeMissing = true);
      return;
    }
    _go(_step + 1);
  }

  bool _stepHasValues(int step) {
    if (step < 1 || step > _groups.length) return true;
    return _groups[step - 1]
        .fields
        .any((f) => _fields[f]!.text.trim().isNotEmpty);
  }

  Widget _guidedStep(BuildContext context, LiveReadiness live) {
    final category = widget.category;
    if (_step == 0) {
      return Column(
        key: const ValueKey('step-0'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StepQuestion(
            icon: ConnectedInformationRegistry.iconForCategory(category.icon),
            question: "Let's add your ${category.name.toLowerCase()}",
            tip: whyItMatters(category.id),
          ),
          ..._memberNotice(),
          ..._documentSection(),
          _basics(),
          _whoseCard(),
        ],
      );
    }
    if (_step <= _groups.length) {
      final group = _groups[_step - 1];
      final (question, tip) = stepQuestion(group.title);
      final counting = live.countingFields;
      return Column(
        key: ValueKey('step-$_step'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StepQuestion(icon: group.icon, question: question, tip: tip),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final f in group.fields)
                    GuidedField(
                      field: f,
                      controller: _fields[f]!,
                      counts: counting.contains(f),
                      note: _notes[f],
                      enabled: !_saving,
                      onFill: (values) => _applyLookup(f, values),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (_step == _groups.length + 1) {
      return Column(
        key: const ValueKey('step-files'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const StepQuestion(
            icon: Icons.mic_none,
            question: 'Say it or snap it',
            tip: 'Easier than typing: record a voice note for your family, '
                'or add photos and papers.',
          ),
          _extrasCard(),
        ],
      );
    }
    return _review(live);
  }

  String get _recordName => _title.text.trim().isNotEmpty
      ? _title.text.trim()
      : (_subtype ?? widget.category.name);

  Widget _review(LiveReadiness live) {
    final filled = [
      for (final f in widget.category.allFields)
        if (_fields[f]!.text.trim().isNotEmpty) f,
    ];
    final toAdd = [
      for (final m in live.missing)
        if (!m.isLink) m,
    ];
    return Column(
      key: const ValueKey('step-review'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const StepQuestion(
          icon: Icons.fact_check_outlined,
          question: 'Ready to save?',
          tip: 'Everything is encrypted on this device before it leaves.',
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_recordName,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(
                  [
                    widget.category.name,
                    if (_subtype != null) _subtype!,
                    if (_whose != whoseOptions.first) 'For $_whose',
                  ].join(' · '),
                  style: const TextStyle(color: ClassicTheme.muted),
                ),
                const Divider(height: 24),
                if (filled.isEmpty)
                  const Text('No details yet — that is fine, you can add '
                      'them any time.')
                else
                  for (final f in filled)
                    DetailRow(field: f, value: _fields[f]!.text.trim()),
                if (_extras.isNotEmpty)
                  Text(
                    '${_extras.length} voice note(s) or file(s) to attach',
                    style: const TextStyle(color: ClassicTheme.muted),
                  ),
              ],
            ),
          ),
        ),
        if (toAdd.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Worth adding for your family',
              style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in toAdd.take(6))
                ActionChip(
                  avatar: const Icon(Icons.add, size: 16),
                  label: Text(m.label),
                  onPressed: () {
                    final i = _groups
                        .indexWhere((g) => g.fields.any(m.fields.contains));
                    if (i >= 0) _go(i + 1);
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildGuided(BuildContext context) {
    final category = widget.category;
    return ListenableBuilder(
      listenable: Listenable.merge([..._fields.values, _title]),
      builder: (context, _) {
        final live = _live;
        final last = _step == _stepCount - 1;
        return Scaffold(
          appBar: AppBar(
            title: Text('Add ${category.name.toLowerCase()}'),
            actions: [_viewToggle()],
          ),
          bottomNavigationBar: Material(
            color: Colors.white,
            elevation: 8,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Row(
                  children: [
                    if (_step > 0)
                      TextButton.icon(
                        onPressed: _saving ? null : () => _go(_step - 1),
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Back'),
                      ),
                    const Spacer(),
                    if (last)
                      FilledButton.icon(
                        onPressed: _saving || _scanning ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.lock_outline),
                        label: Text(_saving ? 'Saving…' : 'Encrypt & save'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: _scanning ? null : _next,
                        iconAlignment: IconAlignment.end,
                        icon: const Icon(Icons.arrow_forward),
                        label: Text(
                            _stepHasValues(_step) ? 'Next' : 'Skip for now'),
                      ),
                  ],
                ),
              ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              GuidedProgressHeader(
                score: live.score,
                step: _step,
                steps: _stepCount,
              ),
              const SizedBox(height: 18),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0.06, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: _guidedStep(context, live),
              ),
            ],
          ),
        );
      },
    );
  }
}
