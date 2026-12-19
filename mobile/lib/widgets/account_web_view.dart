import 'package:flutter/material.dart';

// The Account page on the web: a header with the shield picture, then
// "Account & Security" and "App & Others" side by side (one under the other
// when the window is narrow).

const _ink = Color(0xFF14203A);
const _muted = Color(0xFF4F5A70);
const _blue = Color(0xFF2F5BEA);
const _tile = Color(0xFFEEF3FF);
const _line = Color(0xFFE6EBF5);

/// One row: an icon (or a letter) in a pale tile, a title, a line, and a
/// chevron or a switch.
class AccountRow {
  const AccountRow({
    required this.title,
    this.subtitle,
    this.icon,
    this.letter,
    this.onTap,
    this.toggle,
    this.highlight = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;

  /// Shown instead of an icon (the profile's initial).
  final String? letter;
  final VoidCallback? onTap;

  /// A switch instead of the chevron.
  final ({bool value, ValueChanged<bool> onChanged})? toggle;

  /// The title in blue (Delete account, as in the design).
  final bool highlight;
}

class AccountWebView extends StatelessWidget {
  const AccountWebView({
    super.key,
    required this.security,
    required this.others,
    required this.footer,
  });

  final List<AccountRow> security;
  final List<AccountRow> others;

  /// Notes under the cards.
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900;
      final pad = wide ? 32.0 : 16.0;
      final a = _AccountCard(
          icon: Icons.health_and_safety_outlined,
          title: 'Account & Security',
          rows: security);
      final b = _AccountCard(
          icon: Icons.settings_outlined, title: 'App & Others', rows: others);
      return ListView(
        padding: EdgeInsets.fromLTRB(pad, 0, pad, 110),
        children: [
          _Hero(wide: box.maxWidth >= 720),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: a),
                const SizedBox(width: 22),
                Expanded(child: b),
              ],
            )
          else ...[
            a,
            const SizedBox(height: 18),
            b,
          ],
          const SizedBox(height: 18),
          ...footer,
        ],
      );
    });
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('ACCOUNT & SETTINGS',
            style: TextStyle(
                fontSize: 12.5,
                letterSpacing: 1.6,
                fontWeight: FontWeight.w800,
                color: _blue)),
        const SizedBox(height: 10),
        Text('My Account',
            style: TextStyle(
                fontSize: wide ? 46 : 34,
                height: 1.05,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.4,
                color: _ink)),
        const SizedBox(height: 10),
        const Text(
            'Manage your account, security, devices and preferences.',
            style: TextStyle(fontSize: 16, color: _muted)),
      ],
    );
    return SizedBox(
      height: wide ? 210 : null,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (wide)
            const Positioned.fill(
                child: CustomPaint(painter: _WavesPainter())),
          // The picture has wide clear margins, so it is drawn larger than
          // the header and may reach past it.
          if (wide)
            Positioned(
              right: 10,
              top: -30,
              child: Image.asset('assets/images/account_shield.png',
                  height: 290, excludeFromSemantics: true),
            ),
          Padding(
            padding: EdgeInsets.only(top: 26, bottom: wide ? 0 : 20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                    child: Padding(
                        padding: const EdgeInsets.only(top: 4), child: text)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Soft blue waves behind the header's picture.
class _WavesPainter extends CustomPainter {
  const _WavesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    final back = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [Color(0x00EAF0FF), Color(0xFFEAF0FF)],
        stops: [0.45, 1],
      ).createShader(rect);
    canvas.drawRect(rect, back);
    Path wave(double y, double lift) => Path()
      ..moveTo(w * 0.45, h)
      ..cubicTo(w * 0.62, h * (y + 0.1), w * 0.72, h * (y - lift), w,
          h * (y - lift * 1.4))
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(wave(0.72, 0.3), Paint()..color = const Color(0x55D5E1FF));
    canvas.drawPath(wave(0.88, 0.2), Paint()..color = const Color(0x66C9D8FF));
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _AccountCard extends StatelessWidget {
  const _AccountCard(
      {required this.icon, required this.title, required this.rows});

  final IconData icon;
  final String title;
  final List<AccountRow> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _line),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0F1E3A8A), blurRadius: 24, offset: Offset(0, 8)),
        ],
      ),
      // Its own Material, so the rows' taps work wherever it is shown.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Row(
              children: [
                Icon(icon, color: _blue, size: 34),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          color: _ink)),
                ),
              ],
            ),
          ),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, indent: 4, endIndent: 4, color: _line),
            _Row(rows[i]),
          ],
        ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.row);

  final AccountRow row;

  @override
  Widget build(BuildContext context) {
    final r = row;
    final toggle = r.toggle;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: toggle != null ? () => toggle.onChanged(!toggle.value) : r.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          children: [
            Container(
              width: 70,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _tile,
                borderRadius: BorderRadius.circular(14),
              ),
              child: r.letter != null
                  ? Text(r.letter!,
                      style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          color: _blue))
                  : Icon(r.icon, color: _blue, size: 30),
            ),
            const SizedBox(width: 22),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.title,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: r.highlight ? _blue : _ink)),
                  if (r.subtitle != null && r.subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(r.subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, color: _muted)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (toggle != null)
              Switch(value: toggle.value, onChanged: toggle.onChanged)
            else if (r.onTap != null)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Icon(Icons.chevron_right, color: _ink, size: 28),
              ),
          ],
        ),
      ),
    );
  }
}
