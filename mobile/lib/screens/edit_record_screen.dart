import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/features.dart';
import '../core/readiness.dart';
import '../core/record_whose.dart';
import '../core/secret_guard.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/picked_upload.dart';
import '../widgets/attachment_view.dart';
import '../widgets/guided_form.dart';
import '../widgets/record_form.dart';
import '../widgets/typed_record_form.dart';
import '../widgets/voice_note.dart';

/// What [AppState.decryptFields] shows for a value it couldn't decrypt.
const _undecryptable = '•••• (unable to decrypt)';

/// Edit a record's name, type and details. Values are re-encrypted on this
/// device; people it is shared with keep access to the details they had.
/// Pops with a [RecordEditResult] when something was saved.
///
/// Like adding, editing is guided — one question per step, with the live
/// readiness ring — or "All fields" on one page.
class EditRecordScreen extends StatefulWidget {
  const EditRecordScreen({
    super.key,
    required this.record,
    required this.values,
  });

  final Record record;

  /// The record's decrypted values.
  final Map<String, String> values;

  @override
  State<EditRecordScreen> createState() => _EditRecordScreenState();
}

class _EditRecordScreenState extends State<EditRecordScreen> {
  late final TextEditingController _title =
      TextEditingController(text: widget.record.title);
  late String _subtype = widget.record.subtype;
  late final String _originalWhose =
      widget.values[belongsToField]?.trim().isNotEmpty == true
          ? widget.values[belongsToField]!.trim()
          : whoseOptions.first;
  late String _whose = _originalWhose;
  final Map<String, TextEditingController> _controllers = {};
  late final List<String> _fields;
  late final List<String> _extraFields;
  late final List<String> _types;
  late final IconData _icon;
  late final String _categoryName;
  Category? _category;
  bool _saving = false;

  /// Guided steps (one question at a time) or all fields on one page.
  bool _guided = true;
  int _step = 0;

  /// Voice notes and files to attach (encrypted) when the changes are saved.
  final List<PickedAttachment> _extras = [];

  /// Values this device couldn't decrypt: not editable, so they aren't
  /// overwritten with the placeholder text.
  late final Set<String> _locked = {
    for (final e in widget.values.entries)
      if (e.value == _undecryptable) e.key,
  };

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    for (final c in state.categories) {
      if (c.id == widget.record.category) _category = c;
    }
    final category = _category;
    _categoryName = state.categoryName(widget.record.category);
    _icon = ConnectedInformationRegistry.iconForCategory(category?.icon ?? '');

    final existing = [
      for (final k in widget.values.keys)
        if (!_locked.contains(k) && k != belongsToField) k,
    ];
    final categoryFields = category?.allFields ?? const <String>[];
    if (existing.every(categoryFields.contains)) {
      // A regular record: show the whole category form.
      _fields = [...categoryFields];
      _extraFields = const [];
    } else {
      // Made from connected information: its own fields first, the rest of
      // the category tucked away.
      _fields = existing;
      _extraFields = [
        for (final f in categoryFields)
          if (!existing.contains(f) && !_locked.contains(f)) f,
      ];
    }
    _types = [
      ...?category?.types,
      if (_subtype.isNotEmpty && !(category?.types.contains(_subtype) ?? false))
        _subtype,
    ];
    for (final f in [..._fields, ..._extraFields]) {
      _controllers[f] = TextEditingController(text: widget.values[f] ?? '');
    }

    // The one-page typed form (ADR-014).
    final specs = category?.typeSpecs ?? const <TypeSpec>[];
    _typed = typedFormsEnabled && specs.isNotEmpty;
    if (_typed) {
      _type = typeSpecFor(specs, _subtype);
      final keys = {
        for (final t in specs)
          for (final f in t.valueFields) f.key,
        for (final k in widget.values.keys)
          if (!_locked.contains(k) && k != belongsToField) k,
      };
      for (final k in keys) {
        _controllers.putIfAbsent(
            k, () => TextEditingController(text: widget.values[k] ?? ''));
      }
      for (final l in state.familyLinks) {
        if (l.fromRecord == widget.record.id) {
          _savedLinks.putIfAbsent(l.relationship, () => l);
        }
      }
      if (_type case final type?) {
        for (final f in type.allFields) {
          if (f.isLink) _links[f.key] = _savedLinks[f.linkName]?.toRecord;
        }
        _revealed = revealedFor(type, widget.values, links: _links);
      }
    }
  }

  // ---- The one-page typed form (ADR-014) -----------------------------------

  late final bool _typed;

  /// The form this record opens in: its own type, or the one that took over
  /// its older name, or the category's "Other" type.
  TypeSpec? _type;

  /// Linked record ids by link field key, and the links saved before.
  final Map<String, String?> _links = {};
  final Map<String, RecordLinkModel> _savedLinks = {};

  /// Levels opened after the essential one.
  int _revealed = 0;

  /// The types to choose from: those offered for new records, plus this
  /// record's own if it is kept only for older records.
  List<TypeSpec> get _typeChoices => [
        ...?_category?.pickableTypes,
        if (_type case final t? when t.hidden) t,
      ];

  /// Saved values this type's form doesn't ask for: shown under "Other
  /// details", still editable.
  List<String> get _otherFields {
    final own = {...?_type?.valueFields.map((f) => f.key)};
    return [
      for (final e in widget.values.entries)
        if (!own.contains(e.key) &&
            !_locked.contains(e.key) &&
            e.key != belongsToField &&
            e.value.trim().isNotEmpty)
          e.key,
    ];
  }

  /// The boxes on screen: only these can change.
  Set<String> get _visibleKeys => {
        ...?_type?.valueFields.map((f) => f.key),
        ..._otherFields,
      };

  bool get _linksChanged {
    final type = _type;
    if (type == null) return false;
    return type.allFields.any(
        (f) => f.isLink && _links[f.key] != _savedLinks[f.linkName]?.toRecord);
  }

  String? _secretProblem() {
    final type = _type;
    for (final k in _visibleKeys) {
      final f = type?.field(k);
      final problem = secretProblem(
        _controllers[k]!.text,
        lastFourOnly: f != null && isLastFourField(f),
        cardField: k.toLowerCase().contains('card'),
      );
      if (problem != null) return '${f?.label ?? k}: $problem';
    }
    return null;
  }

  /// Applies link field changes: removes replaced links, adds new ones.
  /// Returns how many failed.
  Future<int> _saveLinks(AppState state) async {
    final type = _type;
    if (type == null) return 0;
    var failed = 0;
    for (final f in type.allFields) {
      if (!f.isLink) continue;
      final before = _savedLinks[f.linkName];
      final after = _links[f.key];
      if (before?.toRecord == after) continue;
      try {
        if (before != null) {
          await state.deleteRecordLink(
              recordId: widget.record.id, linkId: before.id);
        }
        if (after != null) {
          await state.createRecordLink(
            recordId: widget.record.id,
            targetRecordId: after,
            relationship: f.linkName,
          );
        }
      } catch (_) {
        failed++;
      }
    }
    return failed;
  }

  Future<void> _attachFor(String prompt) async {
    final file = await pickAttachment(context,
        title: 'Attach: $prompt',
        maxBytes: attachMaxBytesFor(
            context.read<AppState>(), widget.record.category));
    if (file != null && mounted) setState(() => _extras.add(file));
  }

  @override
  void dispose() {
    _title.dispose();
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final extra in _extras) {
      extra.discard();
    }
    super.dispose();
  }

  Map<String, String> get _changed => {
        for (final e in _controllers.entries)
          if ((!_typed || _visibleKeys.contains(e.key)) &&
              e.value.text.trim() != (widget.values[e.key] ?? '').trim())
            e.key: e.value.text.trim(),
        if (_whose != _originalWhose && !_locked.contains(belongsToField))
          belongsToField: _whose == whoseOptions.first ? '' : _whose,
      };

  bool get _dirty =>
      _changed.isNotEmpty ||
      _extras.isNotEmpty ||
      (_typed && _linksChanged) ||
      _title.text.trim() != widget.record.title ||
      _subtype != widget.record.subtype;

  void _applyLookup(String sourceField, Map<String, String> values) {
    values.forEach((field, value) {
      final controller = _controllers[field];
      if (controller == null) return;
      if (field == sourceField || controller.text.trim().isEmpty) {
        controller.text = value;
      }
    });
  }

  Future<void> _recordVoice() async {
    final note = await recordVoiceNote(context);
    if (note != null && mounted) setState(() => _extras.add(note));
  }

  Future<void> _attachFile() async {
    final file = await pickAttachment(context,
        title: 'Attach a file',
        maxBytes: attachMaxBytesFor(
            context.read<AppState>(), widget.record.category));
    if (file != null && mounted) setState(() => _extras.add(file));
  }

  Future<void> _removeExtra(PickedAttachment extra) async {
    await extra.discard();
    if (mounted) setState(() => _extras.remove(extra));
  }

  Future<void> _save() async {
    if (!_dirty) {
      Navigator.pop(context);
      return;
    }
    if (_typed) {
      final problem = _secretProblem();
      if (problem != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
    }
    final changed = _changed;
    final remaining = {
      for (final e in widget.values.entries)
        if (!changed.containsKey(e.key) && e.value.trim().isNotEmpty) e.key,
      for (final e in changed.entries)
        if (e.value.isNotEmpty) e.key,
    };
    if (remaining.isEmpty && !(_typed && _linksChanged)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Keep at least one detail, or delete the record.'),
      ));
      return;
    }

    setState(() => _saving = true);
    final state = context.read<AppState>();
    final title = _title.text.trim();
    try {
      final result = await state.editRecord(
        record: widget.record,
        changed: changed,
        title: title == widget.record.title ? null : title,
        subtype: _subtype == widget.record.subtype ? null : _subtype,
      );
      final failedLinks = _typed ? await _saveLinks(state) : 0;
      // Voice notes and files added here, each encrypted on upload.
      var failed = 0;
      for (final extra in _extras) {
        try {
          await uploadPicked(
            state,
            recordId: widget.record.id,
            category: widget.record.category,
            picked: extra,
          );
        } catch (_) {
          failed++;
        }
      }
      if (!mounted) return;
      if (_guided && !_typed) {
        final live = _live;
        await showSavedCelebration(
          context,
          name: _recordName,
          score: live.score,
          later: [for (final m in live.missing) m.label],
          headline: '$_recordName is updated',
        );
        if (!mounted) return;
      }
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, result);
      if (failedLinks > 0) {
        messenger.showSnackBar(const SnackBar(
          content: Text('Saved, but a linked record could not be changed. '
              'Try again from the record page.'),
        ));
      } else if (failed > 0) {
        messenger.showSnackBar(SnackBar(
          content: Text('Saved, but $failed of ${_extras.length} voice notes '
              'or files could not be attached. Add them again from the '
              'Documents tab.'),
        ));
      } else if (result.shareFailures > 0) {
        messenger.showSnackBar(SnackBar(
          content: Text(
            "Saved. ${result.shareFailures} of the people this is shared "
            "with couldn't get the new details — share it with them again.",
          ),
        ));
      } else if (result.sharedWith > 0) {
        final who = result.sharedWith == 1 ? 'person' : 'people';
        messenger.showSnackBar(SnackBar(
          content: Text('Saved. The ${result.sharedWith} $who this is '
              'shared with see the new details.'),
        ));
      } else {
        messenger.showSnackBar(const SnackBar(content: Text('Changes saved')));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(kDebugMode
            ? 'Could not save: $e'
            : 'Could not save your changes. Try again.'),
      ));
    }
  }

  Future<bool> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text("Your changes haven't been saved."),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: ClassicTheme.build(),
        child: Builder(builder: _buildScreen),
      );

  /// Both views ask before throwing away unsaved changes.
  Widget _buildScreen(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          final navigator = Navigator.of(context);
          if (_saving) return;
          if (!_dirty || await _confirmDiscard()) navigator.pop();
        },
        child: _typed
            ? _buildTyped(context)
            : _guided
                ? _buildGuided(context)
                : _buildForm(context),
      );

  // ---------------------------------------------------------------------------
  // Pieces shared by both views
  // ---------------------------------------------------------------------------

  String get _recordName => _title.text.trim().isNotEmpty
      ? _title.text.trim()
      : (_subtype.isNotEmpty ? _subtype : _categoryName);

  List<Widget> _lockedNotice() => [
        if (_locked.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            color: const Color(0xFFFFF4E5),
            child: ListTile(
              leading: const Icon(Icons.lock_clock_outlined),
              title: const Text("Some details can't be opened here"),
              subtitle: Text(
                "${_locked.join(', ')} can't be decrypted on this device, "
                'so they are left as they are.',
              ),
            ),
          ),
      ];

  Widget _basics() => RecordBasicsCard(
        nameController: _title,
        types: _types,
        type: _subtype,
        enabled: !_saving,
        onTypeChanged: (v) => setState(() => _subtype = v),
      );

  List<Widget> _whoseCard() => [
        if (!_locked.contains(belongsToField))
          WhoseCard(
            value: _whose,
            myName: context.read<AppState>().displayName,
            family: familyWhoseChoices(context.read<AppState>().contacts,
                context.read<AppState>().userId ?? ''),
            enabled: !_saving,
            onChanged: (v) => setState(() => _whose = v),
          ),
      ];

  Widget _extrasCard() => FormSectionCard(
        title: 'Voice notes & files',
        icon: Icons.mic_none,
        children: [
          const Text(
            'Add a voice note, documents or photos. They are encrypted on '
            'this device and attached when you save. Earlier ones are on '
            'the record’s Documents tab.',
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

  Widget _buildTyped(BuildContext context) {
    final type = _type;
    return Scaffold(
      appBar: AppBar(title: const Text('Edit record')),
      bottomNavigationBar: FormSaveBar(
        label: 'Save changes',
        saving: _saving,
        onPressed: _save,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          RecordFormHeader(
            icon: _icon,
            title: widget.record.title.isEmpty
                ? _categoryName
                : widget.record.title,
            subtitle: 'Edit any detail. Clearing a box removes that detail.',
          ),
          const SizedBox(height: 16),
          ..._lockedNotice(),
          WideRow(
            left: TypeChooserCard(
              types: [for (final t in _typeChoices) t.label],
              selected: type?.label,
              enabled: !_saving,
              onChanged: (label) => setState(() {
                final next = _typeChoices.firstWhere((t) => t.label == label);
                _type = next;
                _subtype = next.label;
                for (final f in next.allFields) {
                  if (f.isLink) {
                    _links.putIfAbsent(
                        f.key, () => _savedLinks[f.linkName]?.toRecord);
                  }
                }
                final values = {
                  for (final e in _controllers.entries) e.key: e.value.text,
                };
                final open = revealedFor(next, values, links: _links);
                if (open > _revealed) _revealed = open;
              }),
            ),
            right: _locked.contains(belongsToField)
                ? const SizedBox.shrink()
                : WhoseDropdownCard(
                    value: _whose,
                    enabled: !_saving,
                    onChanged: (v) => setState(() => _whose = v),
                  ),
          ),
          if (type != null)
            TypedRecordForm(
              key: ValueKey(type.id),
              type: type,
              controllers: _controllers,
              links: _links,
              onLinkChanged: (k, id) => setState(() => _links[k] = id),
              revealed: _revealed,
              onReveal: (n) => setState(() => _revealed = n),
              onAttach: _attachFor,
              onFill: _applyLookup,
              otherFields: _otherFields,
              recordId: widget.record.id,
              enabled: !_saving,
            )
          else
            RecordFieldSections(
              fields: _otherFields,
              controllers: _controllers,
              enabled: !_saving,
              onFill: _applyLookup,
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit record'),
        actions: [_viewToggle()],
      ),
      bottomNavigationBar: FormSaveBar(
        label: 'Save changes',
        saving: _saving,
        onPressed: _save,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          RecordFormHeader(
            icon: _icon,
            title: widget.record.title.isEmpty
                ? _categoryName
                : widget.record.title,
            subtitle: 'Edit any detail. Clearing a box removes that detail.',
          ),
          const SizedBox(height: 16),
          ..._lockedNotice(),
          _basics(),
          ..._whoseCard(),
          RecordFieldSections(
            fields: _fields,
            extraFields: _extraFields,
            controllers: _controllers,
            enabled: !_saving,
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

  late final List<FieldGroup> _groups =
      groupFields([..._fields, ..._extraFields]);

  /// Name & kind, one step per field group, voice notes & files, review.
  int get _stepCount => _groups.length + 3;

  LiveReadiness get _live => LiveReadiness(
        _category == null
            ? const []
            : ReadinessEngine(
                categories: [_category!],
                records: const [],
                links: const [],
              ).checksFor(_category!.id),
        _controllers,
      );

  void _go(int step) {
    FocusScope.of(context).unfocus();
    setState(() => _step = step.clamp(0, _stepCount - 1));
  }

  Widget _guidedStep(LiveReadiness live) {
    if (_step == 0) {
      return Column(
        key: const ValueKey('step-0'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StepQuestion(
            icon: _icon,
            question:
                'Update ${widget.record.title.isEmpty ? 'this record' : widget.record.title}',
            tip: 'Change what is new — everything else stays as it is. '
                'Clearing a box removes that detail.',
          ),
          ..._lockedNotice(),
          _basics(),
          ..._whoseCard(),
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
                      controller: _controllers[f]!,
                      counts: counting.contains(f),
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
            tip: 'Anything new to add? Record a voice note for your family, '
                'or add photos and papers.',
          ),
          _extrasCard(),
        ],
      );
    }
    return _review(live);
  }

  /// "What's changing": each changed detail, old value and new.
  Widget _review(LiveReadiness live) {
    final changed = _changed;
    final title = _title.text.trim();
    final toAdd = [
      for (final m in live.missing)
        if (!m.isLink) m,
    ];
    final rows = <Widget>[
      if (title != widget.record.title)
        _ChangeRow(field: 'Name', before: widget.record.title, after: title),
      if (_subtype != widget.record.subtype)
        _ChangeRow(
            field: 'Kind', before: widget.record.subtype, after: _subtype),
      for (final e in changed.entries)
        _ChangeRow(
          field: e.key == belongsToField ? 'Whose is it' : e.key,
          before: (widget.values[e.key] ?? '').trim(),
          after: e.value,
        ),
    ];
    return Column(
      key: const ValueKey('step-review'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const StepQuestion(
          icon: Icons.fact_check_outlined,
          question: "What's changing",
          tip: 'Saved details are encrypted again on this device.',
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (rows.isEmpty && _extras.isEmpty)
                  const Text('Nothing changed yet. Go back to update any '
                      'detail, or close to keep it as it is.')
                else
                  ...rows,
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
          const Text('Still worth adding for your family',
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
    return ListenableBuilder(
      listenable: Listenable.merge([..._controllers.values, _title]),
      builder: (context, _) {
        final live = _live;
        final last = _step == _stepCount - 1;
        final saveButton = FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.lock_outline),
          label: Text(_saving ? 'Saving…' : 'Save changes'),
        );
        return Scaffold(
          appBar: AppBar(
            title: const Text('Edit record'),
            actions: [
              // A quick fix shouldn't need every step.
              if (!last && _dirty)
                TextButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('Save'),
                ),
              _viewToggle(),
            ],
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
                      saveButton
                    else
                      FilledButton.icon(
                        onPressed: () => _go(_step + 1),
                        iconAlignment: IconAlignment.end,
                        icon: const Icon(Icons.arrow_forward),
                        label: const Text('Next'),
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
                child: _guidedStep(live),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One changed detail: the old value struck through, the new one below.
class _ChangeRow extends StatelessWidget {
  const _ChangeRow({
    required this.field,
    required this.before,
    required this.after,
  });

  final String field;
  final String before;
  final String after;

  @override
  Widget build(BuildContext context) {
    final hide = isSensitiveField(field);
    String show(String v) => hide && v.isNotEmpty ? maskValue(v) : v;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(field,
              style:
                  const TextStyle(fontSize: 12.5, color: ClassicTheme.muted)),
          const SizedBox(height: 2),
          if (before.isNotEmpty)
            Text(
              show(before),
              style: const TextStyle(
                color: ClassicTheme.muted,
                decoration: TextDecoration.lineThrough,
              ),
            ),
          Text(
            after.isEmpty ? 'Removed' : show(after),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: after.isEmpty ? const Color(0xFFB3261E) : ClassicTheme.ink,
            ),
          ),
        ],
      ),
    );
  }
}
