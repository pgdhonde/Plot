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
    this.prefixIcon,
    this.prefixText,
    this.minLines,
    this.maxLines = 1,
    this.enabled = true,
    this.focusNode,
    this.suffixIcon,
    this.label,
    this.date,
  });

  /// The stored field name: picks the lookup and, unless [date] says
  /// otherwise, whether this is a date.
  final String field;

  /// What the box is called, when it differs from [field] (ADR-014 labels).
  final String? label;

  /// Forces the date picker on or off; null follows the field name.
  final bool? date;
  final TextEditingController controller;
  final void Function(Map<String, String> values) onFill;
  final TextInputType? keyboardType;
  final InputBorder? border;

  /// Helper text under the field (e.g. "From your bill — please check").
  final String? note;

  final IconData? prefixIcon;
  final String? prefixText;
  final int? minLines;
  final int maxLines;
  final bool enabled;
  final FocusNode? focusNode;

  /// A button on the right (e.g. "Choose from your family"); a field with a
  /// lookup shows the lookup button instead.
  final Widget? suffixIcon;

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
      helpText: widget.label ?? widget.field,
    );
    if (picked != null) {
      widget.controller.text = formatFieldDate(picked);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.date ?? isDateField(widget.field)) {
      final hasValue = widget.controller.text.trim().isNotEmpty;
      return TextFormField(
        controller: widget.controller,
        readOnly: true,
        enabled: widget.enabled,
        onTap: _pickDate,
        decoration: InputDecoration(
          labelText: widget.label ?? widget.field,
          prefixIcon:
              widget.prefixIcon == null ? null : Icon(widget.prefixIcon),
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
              : const Icon(Icons.expand_more),
        ),
      );
    }

    final lookup = fieldLookups[widget.field];
    return TextFormField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      keyboardType: widget.keyboardType,
      enabled: widget.enabled,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      textCapitalization: lookup != null
          ? TextCapitalization.characters
          : widget.keyboardType == TextInputType.text ||
                  widget.keyboardType == TextInputType.multiline
              ? TextCapitalization.sentences
              : TextCapitalization.none,
      decoration: InputDecoration(
        labelText: widget.label ?? widget.field,
        prefixIcon: widget.prefixIcon == null ? null : Icon(widget.prefixIcon),
        prefixText: widget.prefixText,
        border: widget.border,
        helperText: widget.note ?? lookup?.privacyNote,
        helperMaxLines: 2,
        suffixIcon: lookup == null
            ? widget.suffixIcon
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
