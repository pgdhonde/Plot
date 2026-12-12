import 'package:flutter/material.dart';

import 'core/platform.dart';

/// On the web, fonts bundled with the app so nothing is fetched from Google
/// (ADR-008); the apps keep the system fonts.
String get _fontFamily => AppPlatform.isWeb ? 'WebRoboto' : 'Roboto';
List<String>? get _fontFallback =>
    AppPlatform.isWeb ? const ['WebDevanagari', 'WebEmoji'] : null;

/// Button text names the font too: a style without one would fall back to
/// Flutter's default, which the web would otherwise fetch from Google.
TextStyle get _buttonText => TextStyle(
      fontWeight: FontWeight.w700,
      fontFamily: _fontFamily,
      fontFamilyFallback: _fontFallback,
    );

/// Tijori's look: soft lavender pages with a faint wave, frosted white cards
/// with large radii, a violet accent with gradient pill buttons, and a deep
/// navy spotlight with a peach call to action.
class TijoriTheme {
  // Core palette.
  static const Color brand = Color(0xFF1C2435); // headings, deep ink
  static const Color accent = Color(0xFF6A4FE6); // violet actions
  static const Color ink = Color(0xFF20283A);
  static const Color muted = Color(0xFF7D8697);
  static const Color bg = Color(0xFFF4F1FE);
  static const Color line = Color(0xFFE8E3F6);

  // Supporting tones.
  static const Color overline = Color(0xFF828C9F);
  static const Color softAccent = Color(0xFFEDE8FF); // pale violet fill
  static const Color accentInk = Color(0xFF4E36C2); // violet on pale fill
  static const Color serifAccent = Color(0xFF7562C4); // italic headline words
  static const Color peach = Color(0xFFFFD0B3);
  static const Color peachInk = Color(0xFF182750);
  static const Color chipActive = Color(0xFF263657);
  static const Color ringFill = Color(0xFF7B62EA);
  static const Color ringTrack = Color(0xFFEEEAF8);
  static const Color live = Color(0xFF63846A);

  /// The navy spotlight used for the most important card on a screen.
  static const LinearGradient spotlight = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    stops: [0, 0.72, 1],
    colors: [Color(0xFF111F44), Color(0xFF263A74), Color(0xFF4A519A)],
  );

  /// The logo tile and the round "+" button.
  static const LinearGradient glyph = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF8C6CF7), Color(0xFF5B3FD9)],
  );

  /// Primary buttons: a violet pill.
  static const LinearGradient button = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xFF7B5CF0), Color(0xFF5B4FE0)],
  );

  /// The page behind everything on the home screens.
  static const LinearGradient page = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFF1EDFF), Color(0xFFF7F4FF), Color(0xFFEFEAFE)],
  );

  /// Frosted card fill and edge.
  static const Color glass = Color(0xE6FFFFFF);
  static const Color glassEdge = Color(0xF2FFFFFF);

  static const List<BoxShadow> cardShadow = [
    BoxShadow(color: Color(0x146A4FE6), blurRadius: 30, offset: Offset(0, 10)),
  ];

  static ThemeData build() {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        primary: accent,
        surface: Colors.white,
      ),
      scaffoldBackgroundColor: bg,
      fontFamily: _fontFamily,
      fontFamilyFallback: _fontFallback,
    );
    const pill = StadiumBorder();
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
      // No white bar: the lavender page shows through.
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: glass,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: glassEdge),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          // Height only. A width of infinity (Size.fromHeight) crashes any
          // FilledButton placed in a Row; full-width buttons come from
          // stretched Columns instead.
          minimumSize: const Size(64, 50),
          shape: pill,
          textStyle: _buttonText,
        ).copyWith(
          // The gradient is painted under the ink, so taps still ripple.
          backgroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.disabled)
                  ? const Color(0x1F1C2435)
                  : Colors.transparent),
          backgroundBuilder: (context, states, child) =>
              states.contains(WidgetState.disabled)
                  ? child!
                  : Ink(
                      decoration: const ShapeDecoration(
                        gradient: button,
                        shape: pill,
                        shadows: [
                          BoxShadow(
                              color: Color(0x336A4FE6),
                              blurRadius: 16,
                              offset: Offset(0, 6)),
                        ],
                      ),
                      child: child,
                    ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accentInk,
          backgroundColor: Colors.white,
          side: const BorderSide(color: Color(0xFFCFC3F7)),
          shape: pill,
          textStyle: _buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accentInk,
          textStyle: _buttonText,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: Colors.white,
        selectedColor: chipActive,
        secondarySelectedColor: chipActive,
        side: const BorderSide(color: line),
        shape: const StadiumBorder(),
        labelStyle: const TextStyle(
            fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF7A8699)),
        secondaryLabelStyle: const TextStyle(
            fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
        checkmarkColor: Colors.white,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: softAccent,
        indicatorShape: const StadiumBorder(),
        elevation: 0,
        height: 70,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: s.contains(WidgetState.selected) ? accentInk : muted,
            )),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
              color: s.contains(WidgetState.selected) ? accent : muted,
            )),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dividerTheme: const DividerThemeData(color: line, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE3DEF3)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE3DEF3)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFB4A3F2), width: 1.5),
        ),
      ),
    );
  }
}

/// The original look, kept for the record forms (add, edit, connected
/// record) where the family enters an asset's details.
class ClassicTheme {
  static const Color brand = Color(0xFF12336B);
  static const Color accent = Color(0xFF245BC1);
  static const Color ink = Color(0xFF172840);
  static const Color muted = Color(0xFF52657E);
  static const Color bg = Color(0xFFF7F9FC);
  static const Color line = Color(0xFFE2E8F2);

  static ThemeData build() {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: brand,
        primary: accent,
        surface: Colors.white,
      ),
      scaffoldBackgroundColor: bg,
      fontFamily: _fontFamily,
      fontFamilyFallback: _fontFallback,
    );
    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: ink,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: line),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          minimumSize: const Size(64, 50),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0xFFCCD8E8)),
        ),
      ),
    );
  }
}
