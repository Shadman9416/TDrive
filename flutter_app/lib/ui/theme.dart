import 'package:flutter/material.dart';

class AppColors {
  static const bg = Color(0xFF0A0C12);
  static const surface = Color(0xFF141826);
  static const surface2 = Color(0xFF1B2032);
  static const border = Color(0xFF232940);
  static const text = Color(0xFFF2F4FA);
  static const muted = Color(0xFF8A92AD);
  static const accent = Color(0xFF5A8DFF);
  static const danger = Color(0xFFFF6B81);
  static const glass = Color(0xB8141826);
}

ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: AppColors.accent,
          brightness: Brightness.dark,
          surface: AppColors.bg,
        ).copyWith(
          primary: AppColors.accent,
          surface: AppColors.bg,
          surfaceContainerHighest: AppColors.surface2,
          error: AppColors.danger,
        ),
    scaffoldBackgroundColor: AppColors.bg,
  );
  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        color: AppColors.text,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColors.border),
      ),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.border, space: 1),
  );
}
