import 'package:flutter/material.dart';

/// Shared look for the Prime apps; the brand colour matches the dashboard
/// (`--color-brand-600`).
class PrimeTheme {
  static const brand = Color(0xFF6254D9);

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(seedColor: brand, primary: brand);
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: const Color(0xFFF7F7FB),
      appBarTheme: const AppBarTheme(centerTitle: false, backgroundColor: Color(0xFFF7F7FB), surfaceTintColor: Colors.transparent),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: Color(0xFFE6E6EF))),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE0E0EA))),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE0E0EA))),
      ),
    );
  }
}
