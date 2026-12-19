import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The look shared by the sign-in, create-account and reset-password
/// screens on phones: the brand, the 3D picture beside the headline, rounded
/// fields with icons, the blue gradient button and the soft blue waves.

const signInBlue = Color(0xFF1F5EF0);
const signInBlueDeep = Color(0xFF0B3BB8);
const signInInk = Color(0xFF14203A);
const signInSoft = Color(0xFF5A6478);
const signInLine = Color(0xFFD9DEEA);

/// A phone sign-in page: the waves behind, the content centred and
/// scrollable.
class SignInPage extends StatelessWidget {
  const SignInPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FE),
      body: Stack(
        children: [
          const Positioned.fill(child: CustomPaint(painter: SignInBackdrop())),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The white rounded card the fields sit in.
class SignInCard extends StatelessWidget {
  const SignInCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(26),
        boxShadow: const [
          BoxShadow(
              color: Color(0x141F3C88), blurRadius: 30, offset: Offset(0, 12)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class SignInNote extends StatelessWidget {
  const SignInNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(text, style: const TextStyle(color: signInSoft, height: 1.4)),
      );
}

/// The logo tile and "tijori.ai · THE FAMILY EXPERIENCE".
class SignInBrand extends StatelessWidget {
  const SignInBrand({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // Stand-in until the flower logo file arrives.
        Container(
          key: const ValueKey('brand-logo'),
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF3B8BFF), Color(0xFF1456E8)],
            ),
          ),
          child: const Icon(Icons.filter_vintage, color: Colors.white, size: 32),
        ),
        const SizedBox(width: 14),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                style: TextStyle(
                    fontSize: 30,
                    height: 1.05,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    color: signInInk),
                children: [
                  TextSpan(text: 'tijori'),
                  TextSpan(text: '.ai', style: TextStyle(color: signInBlue)),
                ],
              ),
            ),
            SizedBox(height: 4),
            Text('THE FAMILY EXPERIENCE',
                style: TextStyle(
                    fontSize: 10.5,
                    letterSpacing: 2.4,
                    fontWeight: FontWeight.w500,
                    color: signInSoft)),
          ],
        ),
      ],
    );
  }
}

/// The headline and its line, with the safe beside them.
class SignInHero extends StatelessWidget {
  const SignInHero({
    super.key,
    required this.title,
    required this.line,
    this.image = 'assets/images/sign_in_safe.png',
  });

  final String title;
  final String line;

  /// The 3D picture beside the headline (768 × 512, transparent).
  final String image;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final art = (box.maxWidth * 0.46).clamp(140.0, 230.0);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -14,
            top: -10,
            child: ExcludeSemantics(
              child: Image.asset(
                image,
                width: art,
                cacheWidth: 768,
                fit: BoxFit.contain,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: art * 0.18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints:
                      BoxConstraints(maxWidth: box.maxWidth - art * 0.55),
                  child: Text(
                    title,
                    style: const TextStyle(
                        fontFamily: 'serif',
                        fontSize: 31,
                        height: 1.12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        color: signInInk),
                  ),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints:
                      BoxConstraints(maxWidth: box.maxWidth - art * 0.45),
                  child: Text(line,
                      style: const TextStyle(
                          fontSize: 16, height: 1.45, color: signInSoft)),
                ),
              ],
            ),
          ),
        ],
      );
    });
  }
}

/// "Private by Design · Encrypted on Device · For Your Entire Family".
class SignInPromises extends StatelessWidget {
  const SignInPromises({super.key});

  @override
  Widget build(BuildContext context) {
    Widget item(IconData icon, String text) => Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: signInBlue, size: 24),
              const SizedBox(width: 8),
              Flexible(
                child: Text(text,
                    style: const TextStyle(
                        fontSize: 13, height: 1.25, color: signInInk)),
              ),
            ],
          ),
        );
    Widget bar() => Container(width: 1, height: 34, color: signInLine);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          item(Icons.lock_outline, 'Private\nby Design'),
          bar(),
          item(Icons.phonelink_lock_outlined, 'Encrypted\non Device'),
          bar(),
          item(Icons.groups_outlined, 'For Your\nEntire Family'),
        ],
      ),
    );
  }
}

class SignInField extends StatelessWidget {
  const SignInField({
    super.key,
    required this.controller,
    required this.hint,
    required this.icon,
    required this.validator,
    this.keyboard,
    this.autofill,
    this.capitalization = TextCapitalization.none,
    this.formatters,
    this.obscure = false,
    this.suffix,
    this.prefix,
    this.helper,
    this.maxLength,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final String? Function(String?) validator;
  final TextInputType? keyboard;
  final List<String>? autofill;
  final TextCapitalization capitalization;
  final List<TextInputFormatter>? formatters;
  final bool obscure;
  final Widget? suffix;
  final String? prefix;
  final String? helper;
  final int? maxLength;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder edge(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: c, width: w),
        );
    return TextFormField(
      controller: controller,
      keyboardType: keyboard,
      autofillHints: autofill,
      textCapitalization: capitalization,
      inputFormatters: formatters,
      obscureText: obscure,
      maxLength: maxLength,
      onFieldSubmitted: onSubmitted,
      autocorrect: !obscure,
      enableSuggestions: !obscure,
      style: const TextStyle(fontSize: 16, color: signInInk),
      decoration: InputDecoration(
        labelText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.auto,
        labelStyle: const TextStyle(color: signInSoft),
        filled: true,
        fillColor: Colors.white,
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 14, right: 8),
          child: Icon(icon, color: const Color(0xFF6B7488)),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 52),
        prefixText: prefix,
        suffixIcon: suffix,
        helperText: helper,
        helperStyle: const TextStyle(color: signInSoft, fontSize: 13),
        helperMaxLines: 2,
        counterText: '',
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        border: edge(signInLine),
        enabledBorder: edge(signInLine),
        focusedBorder: edge(signInBlue, 1.6),
        errorBorder: edge(const Color(0xFFC62828)),
        focusedErrorBorder: edge(const Color(0xFFC62828), 1.6),
      ),
      validator: validator,
    );
  }
}

class SignInButton extends StatelessWidget {
  const SignInButton({
    super.key,
    required this.label,
    required this.arrow,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool arrow;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          height: 58,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              colors: onPressed == null && !busy
                  ? const [Color(0xFF9DB3EA), Color(0xFF8AA2DE)]
                  : const [signInBlue, signInBlueDeep],
            ),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x331F5EF0),
                  blurRadius: 18,
                  offset: Offset(0, 8)),
            ],
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onPressed,
            child: Center(
              child: busy
                  ? const SizedBox(
                      height: 22,
                      width: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.4, color: Colors.white))
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(label,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700)),
                        ),
                        if (arrow) ...[
                          const SizedBox(width: 10),
                          const Icon(Icons.arrow_forward,
                              color: Colors.white, size: 22),
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class SignInOr extends StatelessWidget {
  const SignInOr({super.key});

  @override
  Widget build(BuildContext context) => const Row(
        children: [
          Expanded(child: Divider(color: signInLine)),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text('OR',
                style: TextStyle(color: signInSoft, fontWeight: FontWeight.w500)),
          ),
          Expanded(child: Divider(color: signInLine)),
        ],
      );
}

class SignInSwitchButton extends StatelessWidget {
  const SignInSwitchButton({
    super.key,
    required this.lead,
    required this.action,
    required this.onPressed,
  });

  final String lead;
  final String action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        side: const BorderSide(color: signInBlue, width: 1.2),
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        backgroundColor: Colors.white,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text.rich(
              TextSpan(
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w400, color: signInBlue),
                children: [
                  TextSpan(text: '$lead  '),
                  TextSpan(
                      text: action,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 16)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.arrow_forward, color: signInBlue, size: 20),
        ],
      ),
    );
  }
}

/// Soft light-blue waves behind the screen.
class SignInBackdrop extends CustomPainter {
  const SignInBackdrop();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final top = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topRight,
        end: Alignment.bottomLeft,
        colors: [Color(0xFFE3E9FB), Color(0x00F6F8FE)],
      ).createShader(Rect.fromLTWH(w * 0.3, 0, w * 0.7, h * 0.4));
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.45, 0)
        ..quadraticBezierTo(w * 0.75, h * 0.08, w, h * 0.04)
        ..lineTo(w, h * 0.38)
        ..quadraticBezierTo(w * 0.8, h * 0.2, w * 0.45, 0)
        ..close(),
      top,
    );
    final bottom = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x00C9D5F7), Color(0xFFC9D5F7)],
      ).createShader(Rect.fromLTWH(0, h * 0.82, w, h * 0.18));
    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.9)
        ..quadraticBezierTo(w * 0.3, h * 0.84, w * 0.6, h * 0.93)
        ..quadraticBezierTo(w * 0.85, h * 0.99, w, h * 0.92)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      bottom,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
