import 'dart:typed_data';

import 'package:flutter/material.dart';

/// On the website a shared PDF isn't drawn: doing so would load a PDF
/// reader from outside Tijori, which the website never does (ADR-008).
/// Photos and voice notes still open there.
class PdfPages extends StatelessWidget {
  const PdfPages({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Open the Tijori app on your phone to view shared PDFs.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, fontSize: 15),
          ),
        ),
      );
}
