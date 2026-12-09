import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/pdf_text_reader.dart';
import '../core/text_recognition_service.dart';
import '../documents/document_kinds.dart';
import '../documents/document_sorter.dart';
import '../documents/text_helpers.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/attachment_picker.dart';
import '../widgets/record_form.dart';
import 'add_record_screen.dart';

/// "Scan a document": the document is read on this phone, sorted into the
/// right category, and its details fill the form. Nothing is sent anywhere
/// until the user saves — and then only encrypted.
class SmartImportScreen extends StatefulWidget {
  const SmartImportScreen({super.key, this.preloadedText});

  /// Recognised text to sort without OCR (tests).
  @visibleForTesting
  final String? preloadedText;

  @override
  State<SmartImportScreen> createState() => _SmartImportScreenState();
}

enum _Stage { pick, reading, result }

class _SmartImportScreenState extends State<SmartImportScreen> {
  final _sorter = DocumentSorter();
  final _ocr = TextRecognitionService();
  late final _pdf = PdfTextReader(ocr: _ocr);
  _Stage _stage = _Stage.pick;
  PickedAttachment? _file;
  String _text = '';
  SortResult? _result;
  String? _problem;

  /// An existing record that seems to be the same thing.
  Record? _duplicate;
  Map<String, String> _duplicateValues = const {};

  @override
  void initState() {
    super.initState();
    final text = widget.preloadedText;
    if (text != null) {
      _text = text;
      _stage = _Stage.result;
      _result = _sorter.sort(text);
      if (!_result!.recognised) _problem = _notRecognised;
      WidgetsBinding.instance.addPostFrameCallback((_) => _findDuplicate());
    }
  }

  @override
  void dispose() {
    _file?.discard();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await pickAttachment(context,
        title: 'Scan a document', forScanning: true);
    if (picked == null || !mounted) return;
    await _file?.discard();
    setState(() {
      _file = picked;
      _stage = _Stage.reading;
      _problem = null;
      _duplicate = null;
    });

    String text = '';
    if (picked.mimeType == 'application/pdf') {
      try {
        text = await _pdf.read(picked.bytes);
      } catch (_) {
        _problem = "Couldn't read this PDF (it may be password-protected). "
            'Choose what it is instead — the file will still be attached.';
      }
    } else if (!picked.isImage || picked.path == null) {
      _problem = "Couldn't read this file. Choose what it is instead.";
    } else if (!_ocr.isSupported) {
      _problem = 'Automatic reading works on Android, iOS and Windows.';
    } else {
      try {
        text = await _ocr.recognize(picked.path!);
      } catch (_) {
        _problem = "Couldn't read this image. Choose what it is instead.";
      }
    }
    // Sorting is plain text work: keep it off the screen's thread.
    final result = text.trim().isEmpty
        ? _sorter.sort('', fileName: picked.name)
        : await sortInBackground(text, fileName: picked.name);
    if (!mounted) return;
    setState(() {
      _text = text;
      _result = result;
      _stage = _Stage.result;
      if (_problem == null && !result.recognised) {
        _problem = text.trim().isEmpty ? _noText : _notRecognised;
      } else if (_problem == null && text.trim().isEmpty) {
        // Recognised from the file name only: nothing could be filled in.
        _problem = _noText;
      }
    });
    await _findDuplicate();
  }

  /// Same policy, loan, account… already saved? Checked on this phone by
  /// opening the user's own records of that category.
  Future<void> _findDuplicate() async {
    final result = _result;
    final field = result?.kind?.matchField;
    final value = field == null ? null : result!.values[field];
    if (result == null || field == null || value == null) return;
    final state = context.read<AppState>();
    final wanted = compactId(value);
    if (wanted.length < 4) return;
    for (final r in state.records) {
      if (r.category != result.kind!.categoryId) continue;
      if (!r.fields.any((f) => f.fieldKey == field)) continue;
      try {
        final values = await state.decryptRecord(r);
        if (compactId(values[field] ?? '') == wanted) {
          if (mounted) {
            setState(() {
              _duplicate = r;
              _duplicateValues = values;
            });
          }
          return;
        }
      } catch (_) {
        return; // keys not on this device: skip the check
      }
    }
  }

  Future<void> _change() async {
    final kind = await showModalBottomSheet<DocumentKind>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('What is this document?',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              for (final k in documentKinds)
                ListTile(
                  leading: Icon(_iconFor(context, k.categoryId)),
                  title: Text(k.label),
                  onTap: () => Navigator.pop(ctx, k),
                ),
            ],
          ),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    setState(() {
      _result = _sorter.readAs(kind, _text);
      _duplicate = null;
      _problem = null;
    });
    await _findDuplicate();
  }

  Future<void> _continue() async {
    final result = _result;
    final kind = result?.kind;
    if (result == null || kind == null) return _change();
    final state = context.read<AppState>();
    final category =
        state.categories.where((c) => c.id == kind.categoryId).firstOrNull;
    if (category == null) return;
    final file = _file;
    _file = null; // the form attaches it and cleans it up
    final record = await Navigator.of(context).push<Record>(MaterialPageRoute(
      builder: (_) => AddRecordScreen(
        category: category,
        initialSubtype: result.subtype,
        prefill: result.values,
        document: file,
        documentKind: kind.attachmentKind,
      ),
    ));
    if (!mounted) return;
    if (record != null) {
      Navigator.of(context).pop(record);
    } else {
      _file = file; // back from the form without saving: keep it
    }
  }

  /// Adds what the existing record is missing, and attaches the document.
  Future<void> _addToExisting() async {
    final existing = _duplicate;
    final result = _result;
    if (existing == null || result == null) return;
    final state = context.read<AppState>();
    final missing = {
      for (final e in result.values.entries)
        if ((_duplicateValues[e.key] ?? '').trim().isEmpty) e.key: e.value,
    };
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      if (missing.isNotEmpty) {
        await state.editRecord(record: existing, changed: missing);
      }
      final file = _file;
      if (file != null) {
        await state.uploadAttachment(
          recordId: existing.id,
          bytes: file.bytes,
          fileName: file.name,
          mimeType: file.mimeType,
          kind: result.kind!.attachmentKind,
        );
      }
      messenger.showSnackBar(SnackBar(
        content: Text(missing.isEmpty
            ? 'Document added to ${_name(state, existing)}'
            : 'Added ${missing.length} details and the document to '
                '${_name(state, existing)}'),
      ));
      navigator.pop(existing);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
        content: Text("Couldn't update it. Try again."),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan a document')),
      body: switch (_stage) {
        _Stage.pick => _PickView(onPick: _pick),
        _Stage.reading => const _ReadingView(),
        _Stage.result => _ResultView(
            result: _result!,
            problem: _problem,
            fileName: _file?.name,
            duplicate: _duplicate,
            onChange: _change,
            onContinue: _continue,
            onAddToExisting: _addToExisting,
            onScanAnother: _pick,
          ),
      },
    );
  }
}

const _noText = 'No text could be read from this image. Try a sharper, '
    'straight-on photo in good light — or choose what it is and type the '
    'details.';

const _notRecognised =
    "We couldn't tell what this is. Choose below — it still gets attached.";

IconData _iconFor(BuildContext context, String categoryId) =>
    ConnectedInformationRegistry.iconForCategory(context
            .read<AppState>()
            .categories
            .where((c) => c.id == categoryId)
            .firstOrNull
            ?.icon ??
        '');

String _name(AppState state, Record r) => r.title.isNotEmpty
    ? r.title
    : (r.subtype.isNotEmpty ? r.subtype : state.categoryName(r.category));

class _PickView extends StatelessWidget {
  const _PickView({required this.onPick});

  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              colors: [TijoriTheme.brand, TijoriTheme.accent],
            ),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.document_scanner_outlined,
                  color: Colors.white, size: 40),
              SizedBox(height: 12),
              Text(
                'Snap a document — Tijori sorts it',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 6),
              Text(
                "We'll work out what it is, fill in the details and attach "
                'it. You check everything before saving.',
                style: TextStyle(color: Color(0xFFDCE7FB)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: onPick,
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Scan or choose a document'),
        ),
        const SizedBox(height: 22),
        const Text('Works with', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final k in documentKinds) Chip(label: Text(k.label)),
          ],
        ),
        const SizedBox(height: 22),
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lock_outline, size: 18, color: TijoriTheme.muted),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Read on this phone only. The document and its details '
                'never leave the phone unencrypted — not even to Tijori.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ReadingView extends StatelessWidget {
  const _ReadingView();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Reading on this phone…'),
        ],
      ),
    );
  }
}

class _ResultView extends StatelessWidget {
  const _ResultView({
    required this.result,
    required this.problem,
    required this.fileName,
    required this.duplicate,
    required this.onChange,
    required this.onContinue,
    required this.onAddToExisting,
    required this.onScanAnother,
  });

  final SortResult result;
  final String? problem;
  final String? fileName;
  final Record? duplicate;
  final VoidCallback onChange;
  final VoidCallback onContinue;
  final VoidCallback onAddToExisting;
  final VoidCallback onScanAnother;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final kind = result.kind;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (fileName != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                const Icon(Icons.attach_file,
                    size: 18, color: TijoriTheme.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(fileName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: TijoriTheme.muted)),
                ),
              ],
            ),
          ),
        if (kind != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    confidenceLabel(result.confidence).toUpperCase(),
                    style: const TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.3,
                      color: TijoriTheme.muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: const Color(0xFFEEF4FD),
                        child: Icon(_iconFor(context, kind.categoryId),
                            color: TijoriTheme.accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(kind.label,
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.w700)),
                            Text(
                              [
                                state.categoryName(kind.categoryId),
                                if (result.subtype != null) result.subtype!,
                              ].join(' → '),
                              style: const TextStyle(color: TijoriTheme.muted),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                          onPressed: onChange, child: const Text('Change')),
                    ],
                  ),
                  const Divider(height: 24),
                  if (result.values.isEmpty)
                    const Text(
                      "No details could be read — you'll type them on the "
                      'next screen.',
                      style: TextStyle(color: TijoriTheme.muted),
                    )
                  else ...[
                    Text('Found ${result.values.length} details',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    for (final e in result.values.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(fieldIcon(e.key),
                                size: 17, color: TijoriTheme.muted),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text.rich(TextSpan(children: [
                                TextSpan(
                                  text: '${e.key}: ',
                                  style:
                                      const TextStyle(color: TijoriTheme.muted),
                                ),
                                TextSpan(
                                  text: previewValue(
                                    isSensitiveField(e.key)
                                        ? maskValue(e.value)
                                        : e.value,
                                  ),
                                ),
                              ])),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        if (problem != null)
          Card(
            color: const Color(0xFFFFF4E5),
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(problem!),
            ),
          ),
        if (duplicate != null)
          Card(
            color: const Color(0xFFEEF4FD),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'You already have this: ${_name(state, duplicate!)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Add the document and any missing details to it '
                    'instead of creating a copy?',
                    style: TextStyle(color: TijoriTheme.muted),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.tonal(
                    onPressed: onAddToExisting,
                    child: const Text('Add to the existing record'),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: onContinue,
          icon: Icon(kind == null ? Icons.list : Icons.arrow_forward),
          label: Text(kind == null
              ? 'Choose what it is'
              : duplicate != null
                  ? 'Save as a new record instead'
                  : 'Check and save'),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: onScanAnother,
          icon: const Icon(Icons.refresh),
          label: const Text('Scan a different document'),
        ),
      ],
    );
  }
}
