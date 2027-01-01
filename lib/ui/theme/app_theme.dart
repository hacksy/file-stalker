import 'package:flutter/material.dart';

class AppTheme {
  static const Color bgBase = Color(0xFF0F1117);
  static const Color bgSurface = Color(0xFF171A23);
  static const Color bgElevated = Color(0xFF1F2430);
  static const Color borderSubtle = Color(0xFF2B3140);
  static const Color accentPrimary = Color(0xFF5B8CFF);
  static const Color accentSecondary = Color(0xFF38BDF8);
  static const Color statusClean = Color(0xFF34D399);
  static const Color statusPending = Color(0xFFFBBF24);
  static const Color statusError = Color(0xFFF87171);

  static ThemeData darkTheme() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: bgBase,
      colorScheme: const ColorScheme.dark(
        primary: accentPrimary,
        secondary: accentSecondary,
        surface: bgSurface,
        error: statusError,
      ),
      cardTheme: CardThemeData(
        color: bgSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: borderSubtle),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: borderSubtle),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgElevated,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: borderSubtle),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: borderSubtle,
        thickness: 1,
      ),
    );
  }
}
