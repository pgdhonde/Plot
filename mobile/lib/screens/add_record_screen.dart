import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/bill_parser.dart';
import '../core/property_document_parser.dart';
import '../core/text_recognition_service.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/document_scan_card.dart';
import '../widgets/lookup_field.dart';

/// Add a record. Field values are encrypted on-device before upload.
class AddRecordScreen extends StatefulWidget {
  const AddRecordScreen({super.key, required this.category});
  final Category category;

  @override
  State<AddRecordScreen> createState() => _AddRecordScreenState();
}

class _AddRecordScreenState extends State<AddRecordScreen> {
  late String _subtype = widget.category.types.first;
  final _title = TextEditingController();
  final Map<String, TextEditingController> _fields = {};
  bool _saving = false;
  bool _subtypeChosen = false;

  // Document scanning (properties only)
  final _ocr = TextRecognitionService();
  PickedAttachment? _document;
  bool _scanning = false;
  String? _scanMessage;
  final Set<String> _fromDocument = {};

  bool get _canScan => widget.category.id == 'property';

  @override
  void initState() {
    super.initState();
    for (final f in widget.category.fields) {
      _fields[f] = TextEditingController();
    }
  }

  @override
  void dispose() {
    _title.dispose();
    for (final c in _fields.values) {
      c.dispose();
    }
    _document?.discard();
    super.dispose();
  }

  Future<void> _scanDocument() async {
    final picked =
        await pickAttachment(context, title: 'Scan a property document');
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
        final values = scan.valuesFor(widget.category.fields);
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
        // Name the record after the first part of its address.
        final address = scan.address;
        if (_title.text.trim().isEmpty && address != null) {
          _title.text = address.split(',').take(2).join(',').trim();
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
    setState(() => _saving = true);
    final state = context.read<AppState>();
    try {
      final record = await state.createRecord(
            categoryId: widget.category.id,
            subtype: _subtype,
            title: _title.text.trim(),
            fieldValues: {
              for (final e in _fields.entries) e.key: e.value.text,
            },
          );
      final document = _document;
      if (document != null) {
        try {
          await state.uploadAttachment(
            recordId: record.id,
            bytes: document.bytes,
            fileName: document.name,
            mimeType: document.mimeType,
            kind: 'document',
          );
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Saved, but the document could not be '
                    'attached.')));
          }
        }
      }
      if (mounted) {
        await offerDateReminders(
          context,
          record: record,
          fieldValues: {for (final e in _fields.entries) e.key: e.value.text},
        );
      }
      if (mounted) Navigator.of(context).pop();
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
  void _applyLookup(Map<String, TextEditingController> controllers,
      String sourceField, Map<String, String> values) {
    values.forEach((field, value) {
      final controller = controllers[field];
      if (controller == null) return;
      if (field == sourceField || controller.text.trim().isEmpty) {
        controller.text = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Add ${widget.category.name.toLowerCase()}')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF4FD),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.lock_outline, size: 18, color: TijoriTheme.accent),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Field values are encrypted on your device before upload.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF4B6687)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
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
            const SizedBox(height: 18),
          ],
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'Record name'),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            // Keyed so a subtype guessed from a scan shows up.
            key: ValueKey(_subtype),
            initialValue: _subtype,
            decoration: const InputDecoration(labelText: 'Subtype'),
            items: widget.category.types
                .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                .toList(),
            onChanged: (v) => setState(() {
              _subtype = v ?? _subtype;
              _subtypeChosen = true;
            }),
          ),
          const SizedBox(height: 14),
          for (final f in widget.category.fields) ...[
            LookupTextField(
              field: f,
              controller: _fields[f]!,
              note: _fromDocument.contains(f)
                  ? 'From your document — please check'
                  : null,
              onFill: (values) => _applyLookup(_fields, f, values),
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _saving || _scanning ? null : _save,
            child: _saving
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : const Text('Encrypt & save'),
          ),
        ],
      ),
    );
  }
}
