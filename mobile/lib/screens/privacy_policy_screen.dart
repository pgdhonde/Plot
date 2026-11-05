import 'package:flutter/material.dart';

import '../core/privacy_policy_text.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';

/// Tijori's privacy policy, shown as written (see privacy_policy_text.dart).
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy policy')),
      body: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
          children: [
            ContentWidth(
              max: 820,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final b in privacyPolicy) _Block(b)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block(this.block);

  final PolicyBlock block;

  static const _body =
      TextStyle(fontSize: 14, height: 1.55, color: Color(0xFF2E3A50));

  @override
  Widget build(BuildContext context) {
    final b = block;
    switch (b.kind) {
      case 'title':
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(b.text,
              style: const TextStyle(
                  fontSize: 26,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: TijoriTheme.ink)),
        );
      case 'meta':
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(b.text,
              style: const TextStyle(
                  fontSize: 12.5, height: 1.5, color: TijoriTheme.muted)),
        );
      case 'h2':
        return Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 8),
          child: Text(b.text,
              style: const TextStyle(
                  fontSize: 18,
                  height: 1.3,
                  fontWeight: FontWeight.w800,
                  color: TijoriTheme.ink)),
        );
      case 'h3':
        return Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 6),
          child: Text(b.text,
              style: const TextStyle(
                  fontSize: 15,
                  height: 1.35,
                  fontWeight: FontWeight.w800,
                  color: TijoriTheme.ink)),
        );
      case 'bullet':
        return Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('•  ', style: _body),
              Expanded(child: Text(b.text, style: _body)),
            ],
          ),
        );
      case 'table':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: _PolicyTable(rows: b.rows),
        );
      default:
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text.rich(
            TextSpan(children: [
              if (b.lead != null)
                TextSpan(
                    text: '${b.lead} ',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
              TextSpan(text: b.text),
            ]),
            style: _body,
          ),
        );
    }
  }
}

/// A policy table, one card per row: the first column as the card's title
/// and the other columns as labelled lines (readable on a phone).
class _PolicyTable extends StatelessWidget {
  const _PolicyTable({required this.rows});

  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final header = rows.first;
    return Column(
      children: [
        for (final row in rows.skip(1))
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F9FD),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: TijoriTheme.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.first,
                    style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.ink)),
                for (var c = 1; c < row.length; c++) ...[
                  const SizedBox(height: 8),
                  Text(header[c].toUpperCase(),
                      style: const TextStyle(
                          fontSize: 10.5,
                          letterSpacing: 0.8,
                          fontWeight: FontWeight.w800,
                          color: TijoriTheme.muted)),
                  const SizedBox(height: 2),
                  Text(row[c], style: _Block._body),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
