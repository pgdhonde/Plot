import 'package:flutter/material.dart';

import '../core/privacy_controls_text.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';
import 'your_consents_screen.dart';

const _sectionIcons = [
  Icons.storage_outlined,
  Icons.track_changes_outlined,
  Icons.groups_outlined,
  Icons.swap_horiz,
  Icons.download_outlined,
  Icons.edit_outlined,
  Icons.delete_outline,
];

/// Account → Privacy & Data Controls: the sections of the product owner's
/// document, each on its own page, and Your consents (ADR-015).
class PrivacyControlsScreen extends StatelessWidget {
  const PrivacyControlsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy & Data Controls')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFEEF1FF), Color(0xFFF8F9FF)],
                    ),
                    border: Border.all(color: const Color(0xFFE1E6FF)),
                    borderRadius: BorderRadius.circular(17),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Your Privacy & Data Controls',
                          style: TextStyle(
                              fontSize: 22,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                              color: TijoriTheme.ink)),
                      SizedBox(height: 8),
                      Text('Your information is under your control.',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w700)),
                      SizedBox(height: 4),
                      Text(
                        'How Tijori.ai handles your information, sharing and '
                        'your personal-data rights.',
                        style:
                            TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                // ADR-015: the consent ledger, in the app.
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.fact_check_outlined,
                        color: TijoriTheme.accent),
                    title: const Text('Your consents',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text(
                        'What you agreed to and when; email offers on or off'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const YourConsentsScreen())),
                  ),
                ),
                const SizedBox(height: 18),
                const Overline('Your information & choices'),
                const SizedBox(height: 8),
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, s) in privacyControlSections.indexed) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          leading: Icon(_sectionIcons[i],
                              color: i == privacyControlSections.length - 1
                                  ? const Color(0xFFC5221F)
                                  : TijoriTheme.accent),
                          title: Text(s.title,
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: i == privacyControlSections.length - 1
                                      ? const Color(0xFFC5221F)
                                      : null)),
                          subtitle: Text(s.subtitle),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => PrivacyControlPage(section: s),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One section of Privacy & Data Controls.
class PrivacyControlPage extends StatelessWidget {
  const PrivacyControlPage({super.key, required this.section});

  final ControlSection section;

  @override
  Widget build(BuildContext context) {
    const body =
        TextStyle(fontSize: 14, height: 1.55, color: Color(0xFF3F4A5E));
    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(section.heading,
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.ink)),
                const SizedBox(height: 12),
                for (final b in section.blocks)
                  switch (b.kind) {
                    'h' => Padding(
                        padding: const EdgeInsets.only(top: 14, bottom: 6),
                        child: Text(b.text,
                            style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: TijoriTheme.ink)),
                      ),
                    'bullet' => Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 5,
                              height: 5,
                              margin: const EdgeInsets.only(top: 9, right: 10),
                              decoration: const BoxDecoration(
                                  color: TijoriTheme.accent,
                                  shape: BoxShape.circle),
                            ),
                            Expanded(child: Text(b.text, style: body)),
                          ],
                        ),
                      ),
                    _ => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text.rich(
                          TextSpan(style: body, children: [
                            if (b.lead != null)
                              TextSpan(
                                  text: '${b.lead} ',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: TijoriTheme.ink)),
                            TextSpan(text: b.text),
                          ]),
                        ),
                      ),
                  },
              ],
            ),
          ),
        ],
      ),
    );
  }
}
