import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

/// A PDF drawn page by page on this device.
class PdfPages extends StatefulWidget {
  const PdfPages({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  State<PdfPages> createState() => _PdfPagesState();
}

class _PdfPagesState extends State<PdfPages> {
  final List<PdfRaster> _pages = [];
  bool _done = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    Printing.raster(widget.bytes, dpi: 144).listen(
      (page) {
        if (mounted) setState(() => _pages.add(page));
      },
      onError: (_) {
        if (mounted) setState(() => _failed = true);
      },
      onDone: () {
        if (mounted) setState(() => _done = true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_failed && _pages.isEmpty) {
      return const Center(
        child: Text("This PDF can't be shown.",
            style: TextStyle(color: Colors.white70)),
      );
    }
    if (_pages.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return InteractiveViewer(
      maxScale: 5,
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: _pages.length + (_done ? 0 : 1),
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (_, i) => i == _pages.length
            ? const Center(child: CircularProgressIndicator())
            : Image(
                image: PdfRasterImage(_pages[i]),
                fit: BoxFit.contain,
              ),
      ),
    );
  }
}
