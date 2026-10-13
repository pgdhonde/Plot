import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../state/app_state.dart';
import '../widgets/record_form.dart';

/// What [AppState.decryptFields] shows for a value it couldn't decrypt.
const _undecryptable = '•••• (unable to decrypt)';

/// Edit a record's name, type and details. Values are re-encrypted on this
/// device; people it is shared with keep access to the details they had.
/// Pops with a [RecordEditResult] when something was saved.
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
  bool _saving = false;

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
    Category? category;
    for (final c in state.categories) {
      if (c.id == widget.record.category) category = c;
    }
    _categoryName = state.categoryName(widget.record.category);
    _icon = ConnectedInformationRegistry.iconForCategory(category?.icon ?? '');

    final existing = [
      for (final k in widget.values.keys)
        if (!_locked.contains(k) && k != belongsToField) k,
    ];
    final categoryFields = category?.fields ?? const <String>[];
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
  }

  @override
  void dispose() {
    _title.dispose();
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _changed => {
        for (final e in _controllers.entries)
          if (e.value.text.trim() != (widget.values[e.key] ?? '').trim())
            e.key: e.value.text.trim(),
        if (_whose != _originalWhose && !_locked.contains(belongsToField))
          belongsToField: _whose == whoseOptions.first ? '' : _whose,
      };

  bool get _dirty =>
      _changed.isNotEmpty ||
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

  Future<void> _save() async {
    if (!_dirty) {
      Navigator.pop(context);
      return;
    }
    final changed = _changed;
    final remaining = {
      for (final e in widget.values.entries)
        if (!changed.containsKey(e.key) && e.value.trim().isNotEmpty) e.key,
      for (final e in changed.entries)
        if (e.value.isNotEmpty) e.key,
    };
    if (remaining.isEmpty) {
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
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, result);
      if (result.shareFailures > 0) {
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
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (_saving) return;
        if (!_dirty || await _confirmDiscard()) navigator.pop();
      },
      child: Scaffold(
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
            if (!_locked.contains(belongsToField))
              WhoseCard(
                value: whoseOptions.contains(_whose) ? _whose : 'Someone else',
                enabled: !_saving,
                onChanged: (v) => setState(() => _whose = v),
              ),
            RecordBasicsCard(
              nameController: _title,
              types: _types,
              type: _subtype,
              enabled: !_saving,
              onTypeChanged: (v) => setState(() => _subtype = v),
            ),
            RecordFieldSections(
              fields: _fields,
              extraFields: _extraFields,
              controllers: _controllers,
              enabled: !_saving,
              onFill: _applyLookup,
            ),
          ],
        ),
      ),
    );
  }
}
