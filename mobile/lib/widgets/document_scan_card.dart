import 'package:flutter/material.dart';

import 'attachment_picker.dart';

/// Offers to scan a bill or document so its details fill the form, and
/// shows the picked file with the result of reading it.
class DocumentScanCard extends StatelessWidget {
  const DocumentScanCard({
    super.key,
    required this.heading,
    required this.description,
    required this.buttonLabel,
    required this.file,
    required this.scanning,
    required this.message,
    required this.onScan,
    required this.onRemove,
  });

  final String heading;
  final String description;
  final String buttonLabel;
  final PickedAttachment? file;
  final bool scanning;
  final String? message;
  final VoidCallback? onScan;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final file = this.file;
    final message = this.message;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.document_scanner_outlined),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    heading,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (scanning)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(description, style: const TextStyle(fontSize: 12)),
            if (message != null) ...[
              const SizedBox(height: 10),
              Text(message),
            ],
            const SizedBox(height: 8),
            if (file == null)
              OutlinedButton.icon(
                onPressed: onScan,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(buttonLabel),
              )
            else
              Row(
                children: [
                  Icon(file.isImage
                      ? Icons.image_outlined
                      : Icons.picture_as_pdf_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(onPressed: onScan, child: const Text('Replace')),
                  IconButton(
                    tooltip: 'Remove',
                    onPressed: onRemove,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
