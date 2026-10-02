import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';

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
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await context.read<AppState>().createRecord(
            categoryId: widget.category.id,
            subtype: _subtype,
            title: _title.text.trim(),
            fieldValues: {
              for (final e in _fields.entries) e.key: e.value.text,
            },
          );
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
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'Record name'),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            value: _subtype,
            decoration: const InputDecoration(labelText: 'Subtype'),
            items: widget.category.types
                .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                .toList(),
            onChanged: (v) => setState(() => _subtype = v ?? _subtype),
          ),
          const SizedBox(height: 14),
          for (final f in widget.category.fields) ...[
            TextField(
              controller: _fields[f],
              decoration: InputDecoration(labelText: f),
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _saving ? null : _save,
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
