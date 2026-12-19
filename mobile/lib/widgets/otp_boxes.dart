import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A 6-digit code as six boxes, one digit in each.
///
/// Underneath is one ordinary text field (invisible), so typing, deleting,
/// pasting the whole code and the phone's SMS autofill all work as usual;
/// the boxes only show what it holds. Tapping anywhere on the boxes opens
/// the keyboard.
class OtpBoxes extends StatefulWidget {
  const OtpBoxes({
    super.key,
    required this.controller,
    this.label,
    this.helper,
    this.enabled = true,
    this.autofill = true,
    this.autofocus = false,
    this.errorText,
    this.validator,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;

  /// Shown above the boxes ("Code from your email").
  final String? label;

  /// Shown below the boxes, when there is no error.
  final String? helper;
  final bool enabled;

  /// Offer the code from an incoming SMS (Android / iOS autofill).
  final bool autofill;
  final bool autofocus;

  /// An error to show below the boxes (e.g. from the server).
  final String? errorText;

  /// Checked when the surrounding Form validates.
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  static const length = 6;

  @override
  State<OtpBoxes> createState() => _OtpBoxesState();
}

class _OtpBoxesState extends State<OtpBoxes> {
  final _focus = FocusNode();

  static const _ink = Color(0xFF14203A);
  static const _line = Color(0xFFD9DEEA);
  static const _blue = Color(0xFF1F5EF0);
  static const _red = Color(0xFFC62828);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_redraw);
    _focus.addListener(_redraw);
  }

  @override
  void didUpdateWidget(OtpBoxes old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_redraw);
      widget.controller.addListener(_redraw);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_redraw);
    _focus.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return FormField<String>(
      validator: widget.validator == null
          ? null
          : (_) => widget.validator!(widget.controller.text),
      builder: (field) {
        final text = widget.controller.text;
        final error = widget.errorText ?? field.errorText;
        final focused = _focus.hasFocus;
        Widget box(int i) {
          final digit = i < text.length ? text[i] : '';
          // The box the next digit goes into.
          final current = focused &&
              (i == text.length ||
                  (text.length == OtpBoxes.length && i == OtpBoxes.length - 1));
          return Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: widget.enabled ? Colors.white : const Color(0xFFF3F5FA),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: error != null
                      ? _red
                      : current
                          ? _blue
                          : digit.isNotEmpty
                              ? const Color(0xFFAFC0F2)
                              : _line,
                  width: current ? 1.8 : 1.2,
                ),
              ),
              child: Text(digit,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w700, color: _ink)),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.label != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(widget.label!,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: Color(0xFF5A6478))),
              ),
            Semantics(
              label: widget.label ?? '6-digit code',
              child: SizedBox(
                height: 56,
                child: Stack(
                  children: [
                    Row(
                      children: [
                        for (var i = 0; i < OtpBoxes.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          box(i),
                        ],
                      ],
                    ),
                    // The real field, invisible, over the boxes.
                    Positioned.fill(
                      child: TextField(
                        controller: widget.controller,
                        focusNode: _focus,
                        enabled: widget.enabled,
                        autofocus: widget.autofocus,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        autofillHints: widget.autofill
                            ? const [AutofillHints.oneTimeCode]
                            : null,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(OtpBoxes.length),
                        ],
                        showCursor: false,
                        // No drag handles over the boxes; long-press still
                        // offers Paste.
                        selectionControls: _NoHandles(),
                        autocorrect: false,
                        enableSuggestions: false,
                        expands: true,
                        maxLines: null,
                        style: const TextStyle(
                            color: Colors.transparent, fontSize: 1),
                        cursorColor: Colors.transparent,
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.zero,
                          counterText: '',
                        ),
                        onChanged: (v) {
                          field.didChange(v);
                          widget.onChanged?.call(v);
                        },
                        onSubmitted: widget.onSubmitted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (error != null || widget.helper != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 2),
                child: Text(error ?? widget.helper!,
                    style: TextStyle(
                        fontSize: 12.5,
                        color: error != null ? _red : const Color(0xFF5A6478))),
              ),
          ],
        );
      },
    );
  }
}

/// The usual selection behaviour without the drag handles (the field is
/// invisible, so its handles would float over the boxes).
class _NoHandles extends MaterialTextSelectionControls {
  @override
  Widget buildHandle(BuildContext context, TextSelectionHandleType type,
          double textLineHeight,
          [VoidCallback? onTap]) =>
      const SizedBox.shrink();

  @override
  Size getHandleSize(double textLineHeight) => Size.zero;
}
