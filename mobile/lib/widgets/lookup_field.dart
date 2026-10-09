import 'package:flutter/material.dart';

import '../core/date_fields.dart';
import '../core/field_lookups.dart';

/// Text field that, when its field name has a registered [FieldLookup],
/// offers a lookup button that fills related fields via [onFill].
class LookupTextField extends StatefulWidget {
  const LookupTextField({
    super.key,
    required this.field,
    required this.controller,
    required this.onFill,
    this.keyboardType,
    this.border,
    this.note,
  });

  final String field;
  final TextEditingController controller;
  final void Function(Map<String, String> values) onFill;
  final TextInputType? keyboardType;
  final InputBorder? border;

  /// Helper text under the field (e.g. "From your bill — please check").
  final String? note;

  @override
  State<LookupTextField> createState() => _LookupTextFieldState();
}

class _LookupTextFieldState extends State<LookupTextField> {
  bool _busy = false;

  Future<void> _run(FieldLookup lookup) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final values = await lookup.lookup(widget.controller.text);
      widget.onFill(values);
      messenger
          .showSnackBar(const SnackBar(content: Text('Details filled in')));
    } on LookupException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: parseFieldDate(widget.controller.text) ?? now,
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year + 50),
      helpText: widget.field,
    );
    if (picked != null) {
      widget.controller.text = formatFieldDate(picked);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (isDateField(widget.field)) {
      final hasValue = widget.controller.text.trim().isNotEmpty;
      return TextFormField(
        controller: widget.controller,
        readOnly: true,
        onTap: _pickDate,
        decoration: InputDecoration(
          labelText: widget.field,
          hintText: 'Tap to choose a date',
          border: widget.border,
          helperText: widget.note,
          helperMaxLines: 2,
          suffixIcon: hasValue
              ? IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    widget.controller.clear();
                    setState(() {});
                  },
                )
              : const Icon(Icons.event_outlined),
        ),
      );
    }

    final lookup = fieldLookups[widget.field];
    return TextFormField(
      controller: widget.controller,
      keyboardType: widget.keyboardType,
      textCapitalization: lookup == null
          ? TextCapitalization.none
          : TextCapitalization.characters,
      decoration: InputDecoration(
        labelText: widget.field,
        border: widget.border,
        helperText: widget.note ?? lookup?.privacyNote,
        helperMaxLines: 2,
        suffixIcon: lookup == null
            ? null
            : _busy
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    tooltip: 'Look up',
                    icon: const Icon(Icons.manage_search),
                    onPressed: () => _run(lookup),
                  ),
      ),
    );
  }
}
