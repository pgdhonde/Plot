import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/bill_parser.dart';
import '../core/connected_information_registry.dart';
import '../core/text_recognition_service.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/document_scan_card.dart';
import '../widgets/lookup_field.dart';

/// Topics whose information usually arrives as a bill.
const _billTopics = {'maintenance', 'tax', 'utilities'};
const _propertyAddressField = 'Address / location';

class AddConnectedRecordScreen extends StatefulWidget {
  const AddConnectedRecordScreen({
    super.key,
    required this.sourceRecord,
    required this.topic,
  });

  final Record sourceRecord;
  final ConnectedTopic topic;

  @override
  State<AddConnectedRecordScreen> createState() =>
      _AddConnectedRecordScreenState();
}

class _AddConnectedRecordScreenState extends State<AddConnectedRecordScreen> {
  final _formKey = GlobalKey<FormState>();
  final Map<String, TextEditingController> _controllers = {};

  bool _saving = false;
  late String _subtype;

  // Bill scanning
  final _ocr = TextRecognitionService();
  PickedAttachment? _bill;
  bool _scanning = false;
  String? _scanMessage;
  final Set<String> _fromBill = {};
  String? _billAddress;
  bool _saveAddressToSource = true;

  bool get _isBillTopic => _billTopics.contains(widget.topic.id);

  /// Offer the bill's address only when the property doesn't have one yet.
  bool get _canOfferAddress =>
      _billAddress != null &&
      widget.sourceRecord.category == 'property' &&
      !context
          .read<AppState>()
          .records
          .where((r) => r.id == widget.sourceRecord.id)
          .expand((r) => r.fields)
          .any((f) => f.fieldKey == _propertyAddressField);

  @override
  void initState() {
    super.initState();
    _subtype = widget.topic.destinationSubtype;
    for (final field in widget.topic.fields) {
      _controllers[field] = TextEditingController();
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _bill?.discard();
    super.dispose();
  }

  Future<void> _scanBill() async {
    final picked = await pickAttachment(context, title: 'Scan a bill');
    if (picked == null || !mounted) return;
    await _bill?.discard();
    setState(() {
      _bill = picked;
      _scanning = true;
      _scanMessage = null;
      _fromBill.clear();
      _billAddress = null;
    });

    String message;
    try {
      if (!picked.isImage || picked.path == null) {
        message = "PDF attached. Reading PDFs isn't supported yet — "
            'please type the details.';
      } else if (!_ocr.isSupported) {
        message = 'Bill attached. Automatic reading works on Android, iOS and '
            'Windows — please type the details here.';
      } else {
        final text = await _ocr.recognize(picked.path!);
        final scan = BillParser().parse(text);
        final values = scan.valuesFor(widget.topic.fields);
        for (final entry in values.entries) {
          final controller = _controllers[entry.key]!;
          if (controller.text.trim().isEmpty) {
            controller.text = entry.value;
            _fromBill.add(entry.key);
          }
        }
        _billAddress = scan.fullAddress;
        message = _fromBill.isEmpty
            ? "Couldn't read details from this bill. It is still attached "
                '— please type the details.'
            : 'Filled ${_fromBill.length} details from the bill. Please '
                'check them before saving.';
      }
    } catch (_) {
      message = "Couldn't read this bill. It is still attached — please "
          'type the details.';
    }
    if (mounted) {
      setState(() {
        _scanning = false;
        _scanMessage = message;
      });
    }
  }

  Future<void> _removeBill() async {
    await _bill?.discard();
    setState(() {
      _bill = null;
      _scanMessage = null;
      _billAddress = null;
      _fromBill.clear();
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final state = context.read<AppState>();

    final fieldValues = <String, String>{
      for (final entry in _controllers.entries)
        if (entry.value.text.trim().isNotEmpty)
          entry.key: entry.value.text.trim(),
    };

    if (fieldValues.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Fill in at least one detail')),
      );
      return;
    }

    setState(() {
      _saving = true;
    });

    try {
      final newRecord = await state.createRecord(
        categoryId: widget.topic.destinationCategory,
        subtype: _subtype,
        title: _titleFrom(fieldValues, state),
        fieldValues: fieldValues,
      );

      await state.createRecordLink(
        recordId: widget.sourceRecord.id,
        targetRecordId: newRecord.id,
        relationship: widget.topic.relationship,
      );

      // The record is saved; extra steps report their own failures.
      final problems = <String>[];
      final bill = _bill;
      if (bill != null) {
        try {
          await state.uploadAttachment(
            recordId: newRecord.id,
            bytes: bill.bytes,
            fileName: bill.name,
            mimeType: bill.mimeType,
            kind: 'bill',
          );
        } catch (_) {
          problems.add('the bill could not be attached');
        }
      }
      if (_canOfferAddress && _saveAddressToSource) {
        try {
          await state.updateRecordFields(
            widget.sourceRecord.id,
            {_propertyAddressField: _billAddress!},
          );
        } catch (_) {
          problems.add('the property address could not be updated');
        }
      }

      if (!mounted) return;
      if (problems.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved, but ${problems.join(' and ')}.')),
        );
      }
      await offerDateReminders(
        context,
        record: newRecord,
        fieldValues: fieldValues,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save connected information: $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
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
    final topic = widget.topic;

    return Scaffold(
      appBar: AppBar(
        title: Text(topic.label),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(topic.icon, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          topic.label,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(topic.helpText),
                        const SizedBox(height: 8),
                        Text(
                          'This will be saved under '
                          '${context.watch<AppState>().categoryName(topic.destinationCategory)} → '
                          '$_subtype and linked to '
                          '${widget.sourceRecord.title}.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            if (_isBillTopic) ...[
              DocumentScanCard(
                heading: 'Have the bill? Scan it to fill this in',
                description: 'The bill is read on this device and saved with '
                    'the record, encrypted. It never leaves the device '
                    'unencrypted.',
                buttonLabel: 'Scan bill',
                file: _bill,
                scanning: _scanning,
                message: _scanMessage,
                onScan: _saving || _scanning ? null : _scanBill,
                onRemove: _saving || _scanning ? null : _removeBill,
              ),
              const SizedBox(height: 18),
            ],
            if (topic.subtypeOptions.length > 1) ...[
              DropdownButtonFormField<String>(
                initialValue: _subtype,
                decoration: const InputDecoration(
                  labelText: 'Type',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final option in topic.subtypeOptions)
                    DropdownMenuItem(value: option, child: Text(option)),
                ],
                onChanged: _saving
                    ? null
                    : (value) {
                        if (value != null) setState(() => _subtype = value);
                      },
              ),
              const SizedBox(height: 18),
            ],
            ...topic.fields.map(
              (field) => Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: LookupTextField(
                  field: field,
                  controller: _controllers[field]!,
                  keyboardType: _keyboardFor(field),
                  border: const OutlineInputBorder(),
                  note: _fromBill.contains(field)
                      ? 'From your bill — please check'
                      : null,
                  onFill: (values) => _applyLookup(_controllers, field, values),
                ),
              ),
            ),
            if (_canOfferAddress)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _saveAddressToSource,
                onChanged: (v) =>
                    setState(() => _saveAddressToSource = v ?? false),
                title: Text(
                    'Also save this address to ${widget.sourceRecord.title}'),
                subtitle: Text(_billAddress!),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.link),
              label: Text(
                _saving ? 'Saving...' : 'Save & Connect',
              ),
            ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  /// The record is named after the first detail filled in (e.g. the insurer
  /// or lender); if none is usable, after its destination category.
  String _titleFrom(Map<String, String> fieldValues, AppState state) {
    for (final field in widget.topic.fields) {
      final value = fieldValues[field];
      if (value != null && value.isNotEmpty) return value;
    }
    return state.categoryName(widget.topic.destinationCategory);
  }

  TextInputType _keyboardFor(String field) {
    final value = field.toLowerCase();

    if (value.contains('email')) {
      return TextInputType.emailAddress;
    }

    if (value.contains('phone') ||
        value.contains('amount') ||
        value.contains('premium') ||
        value.contains('instalment') ||
        value.contains('sum insured')) {
      return TextInputType.number;
    }

    return TextInputType.text;
  }
}
