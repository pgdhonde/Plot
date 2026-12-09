import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/bill_parser.dart';
import '../core/connected_information_registry.dart';
import '../core/text_recognition_service.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/document_scan_card.dart';
import '../widgets/record_form.dart';
import '../widgets/share_widgets.dart';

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

  /// Optional name. Names aren't encrypted, so it is never filled in from
  /// the details (e.g. the insurer or lender) — the user chooses it.
  final _name = TextEditingController();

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
    _name.dispose();
    _bill?.discard();
    super.dispose();
  }

  Future<void> _scanBill() async {
    final picked = await pickAttachment(context,
        title: 'Scan a bill', forScanning: true);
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
        title: _name.text.trim().isEmpty
            ? widget.topic.label
            : _name.text.trim(),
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
      await offerToShareConnected(
        context,
        source: widget.sourceRecord,
        connected: newRecord,
        what: widget.topic.label,
      );
      if (!mounted) return;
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
  void _applyLookup(String sourceField, Map<String, String> values) {
    values.forEach((field, value) {
      final controller = _controllers[field];
      if (controller == null) return;
      if (field == sourceField || controller.text.trim().isEmpty) {
        controller.text = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: ClassicTheme.build(),
        child: Builder(builder: _buildForm),
      );

  Widget _buildForm(BuildContext context) {
    final topic = widget.topic;
    final state = context.watch<AppState>();
    final source = widget.sourceRecord.title.isEmpty
        ? state.categoryName(widget.sourceRecord.category)
        : widget.sourceRecord.title;
    final where = state.categoryName(topic.destinationCategory) +
        (_subtype.isEmpty ? '' : ' → $_subtype');

    return Scaffold(
      appBar: AppBar(title: Text(topic.label)),
      bottomNavigationBar: FormSaveBar(
        label: 'Save & connect',
        icon: Icons.link,
        saving: _saving,
        onPressed: _scanning ? null : _save,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            RecordFormHeader(
              icon: topic.icon,
              title: topic.label,
              subtitle: topic.helpText,
            ),
            const SizedBox(height: 12),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF4FD),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.link, size: 18, color: ClassicTheme.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Linked to $source · also saved under $where',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF34507A),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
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
              const SizedBox(height: 16),
            ],
            RecordBasicsCard(
              nameController: _name,
              nameHint: topic.label,
              types: topic.subtypeOptions,
              type: _subtype,
              enabled: !_saving,
              onTypeChanged: (v) => setState(() => _subtype = v),
            ),
            RecordFieldSections(
              fields: topic.fields,
              controllers: _controllers,
              enabled: !_saving,
              notes: {
                for (final f in _fromBill) f: 'From your bill — please check',
              },
              onFill: _applyLookup,
            ),
            if (_canOfferAddress)
              Card(
                child: CheckboxListTile(
                  value: _saveAddressToSource,
                  onChanged: (v) =>
                      setState(() => _saveAddressToSource = v ?? false),
                  title: Text('Also save this address to $source'),
                  subtitle: Text(_billAddress!),
                ),
              ),
          ],
        ),
      ),
    );
  }

}
