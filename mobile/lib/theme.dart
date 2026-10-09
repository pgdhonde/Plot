import 'package:flutter/material.dart';

/// Tijori brand theme — deep blue, matching the mobile prototype.
class TijoriTheme {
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
      fontFamily: 'Roboto',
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
          // Height only. A width of infinity (Size.fromHeight) crashes any
          // FilledButton placed in a Row; full-width buttons come from
          // stretched Columns instead.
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
