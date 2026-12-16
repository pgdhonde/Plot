import 'package:flutter/material.dart';

import '../core/open_link.dart';
import '../screens/link_device_screen.dart' show QrCodeView;
import '../theme.dart';

/// Links on the web sign-in page. Constants only (see [openLink]).
const kPlayStoreUrl =
    'https://play.google.com/store/apps/details?id=ai.tijori.tijori';
const kSiteUrl = 'https://tijori.ai/';
const kPrivacyUrl = 'https://tijori.ai/privacy';
const kHelpEmail = 'founder@tijori.ai';

// The landing page's colours (site/index.html), so tijori.ai and the
// sign-in page look like one product.
const _navy = Color(0xFF102B4D);
const _navyMid = Color(0xFF142D47);
const _navyLight = Color(0xFF1D3D66);
const _gold = Color(0xFFF2C46D);
const _panelText = Color(0xFFC9D5E4);
const _panelSoft = Color(0xFFAFC0D4);

/// The web sign-in page around [form]: a navy panel about Tijori beside the
/// form on wide screens; a short navy band above it on narrow ones.
/// Layout and words only; signing in is all in [form].
class WebSignInLayout extends StatelessWidget {
  const WebSignInLayout({super.key, required this.form});

  /// Wide enough for the panel beside the form.
  static const wideFrom = 900.0;

  final Widget form;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= wideFrom;
      final side = Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(
              horizontal: wide ? 24 : 16, vertical: wide ? 48 : 20),
          child: Column(
            children: [
              if (!wide) const _Band(),
              if (!wide) const SizedBox(height: 16),
              _Card(form: form, wide: wide),
              const SizedBox(height: 24),
              const _Footer(),
            ],
          ),
        ),
      );
      if (!wide) return ColoredBox(color: TijoriTheme.bg, child: side);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: box.maxWidth * 0.46, child: const _Panel()),
          Expanded(
            child: ColoredBox(color: TijoriTheme.bg, child: side),
          ),
        ],
      );
    });
  }
}

const _gradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [_navy, _navyMid, _navyLight],
  stops: [0, .55, 1],
);

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) => const Text.rich(
        TextSpan(
          style: TextStyle(
              fontSize: 30, fontWeight: FontWeight.w700, color: Colors.white),
          children: [
            TextSpan(text: 'tijori'),
            TextSpan(text: '.ai', style: TextStyle(color: Color(0xFF8EA0FF))),
          ],
        ),
      );
}

Widget _headline(double size) => Text.rich(
      TextSpan(
        style: TextStyle(
            fontSize: size,
            height: 1.15,
            fontWeight: FontWeight.w700,
            color: Colors.white),
        children: const [
          TextSpan(text: 'Everything your family needs to know. '),
          TextSpan(text: 'In one place.', style: TextStyle(color: _gold)),
        ],
      ),
    );

/// Wide screens: the navy panel on the left.
class _Panel extends StatelessWidget {
  const _Panel();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: _gradient),
      // At least the window's height, so the photo sits at the bottom; a
      // short window scrolls instead of cutting the panel off.
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(64, 56, 64, 48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _top(),
                  Padding(
                    padding: const EdgeInsets.only(top: 32),
                    child: _photo(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _top() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _Wordmark(),
          const SizedBox(height: 64),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _headline(40),
                const SizedBox(height: 18),
                const Text(
                  'Documents, assets, contacts, instructions and '
                  'reminders, organised for the people who will '
                  'need them.',
                  style: TextStyle(
                      color: _panelText, fontSize: 17, height: 1.55),
                ),
                const SizedBox(height: 36),
                const _Point(
                  icon: Icons.lock_outline,
                  title: 'Encrypted on your device',
                  body: 'Your documents and records are encrypted on '
                      'your device before they are uploaded.',
                ),
                const _Point(
                  icon: Icons.family_restroom,
                  title: 'You choose who sees what',
                  body: 'Share each record only with the family '
                      'members who need it.',
                ),
                const _Point(
                  icon: Icons.handshake_outlined,
                  title: 'Family and trusted contacts',
                  body: 'Add the people who should be in your Tijori '
                      'circle.',
                ),
              ],
            ),
          ),
        ],
      );

  Widget _photo() => Row(children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white24, width: 3),
          ),
          child: ClipOval(
            child: Image.asset(
              'assets/images/sign_in_family.jpg',
              fit: BoxFit.cover,
              // A missing picture leaves the ring empty, nothing more.
              errorBuilder: (_, __, ___) => const SizedBox(),
            ),
          ),
        ),
        const SizedBox(width: 14),
        const Flexible(
          child: Text(
            'Built for Indian families:\n34 categories across 6 '
            'areas of life.',
            style: TextStyle(
                color: _panelSoft, fontSize: 14, height: 1.45),
          ),
        ),
      ]);
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: _gold, size: 21),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(body,
                      style: const TextStyle(
                          color: _panelSoft, fontSize: 14, height: 1.45)),
                ],
              ),
            ),
          ],
        ),
      );
}

/// Narrow screens: a short navy band above the card.
class _Band extends StatelessWidget {
  const _Band();

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 440),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(24, 26, 24, 26),
        decoration: BoxDecoration(
          gradient: _gradient,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Wordmark(),
            const SizedBox(height: 16),
            _headline(23),
          ],
        ),
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.form, required this.wide});

  final Widget form;
  final bool wide;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 440),
        padding: wide
            ? const EdgeInsets.fromLTRB(40, 40, 40, 32)
            : const EdgeInsets.fromLTRB(22, 28, 22, 24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: TijoriTheme.line),
          boxShadow: const [
            BoxShadow(
                color: Color(0x12142D47), blurRadius: 40, offset: Offset(0, 10)),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Welcome back',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: TijoriTheme.brand)),
            const SizedBox(height: 6),
            const Text("Sign in to your family's Tijori",
                style: TextStyle(color: TijoriTheme.muted, fontSize: 15)),
            const SizedBox(height: 24),
            form,
            const SizedBox(height: 26),
            const Row(children: [
              Expanded(child: Divider()),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text('New to Tijori?',
                    style: TextStyle(color: TijoriTheme.muted, fontSize: 13)),
              ),
              Expanded(child: Divider()),
            ]),
            const SizedBox(height: 16),
            _GetApp(showQr: wide),
          ],
        ),
      );
}

/// Accounts are created in the app (ADR-008), so new visitors are sent
/// there. The QR code is drawn here; on a phone it is left out, as a phone
/// can't scan its own screen.
class _GetApp extends StatelessWidget {
  const _GetApp({required this.showQr});

  final bool showQr;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF4F6FD),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(children: [
          if (showQr) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: const QrCodeView(data: kPlayStoreUrl, size: 76),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Create your account in the app',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: TijoriTheme.brand)),
                const SizedBox(height: 4),
                Text(
                  showQr
                      ? 'Scan to get Tijori on Android, set up your family, '
                          'then sign in here.'
                      : 'Get Tijori on Android, set up your family, then '
                          'sign in here.',
                  style: const TextStyle(
                      color: Color(0xFF59627A), fontSize: 13.5, height: 1.45),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  onPressed: () => openLink(kPlayStoreUrl),
                  // An icon, not "→": the web font has no arrow.
                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text('Get it on Google Play')),
                    SizedBox(width: 4),
                    Icon(Icons.arrow_forward, size: 16),
                  ]),
                ),
              ],
            ),
          ),
        ]),
      );
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    Widget link(String text, String url) => TextButton(
          style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF59627A),
              textStyle: const TextStyle(fontSize: 13)),
          onPressed: () => openLink(url),
          child: Text(text),
        );
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 4,
      children: [
        link('tijori.ai', kSiteUrl),
        link('Privacy policy', kPrivacyUrl),
        link('Help: $kHelpEmail', 'mailto:$kHelpEmail'),
      ],
    );
  }
}
