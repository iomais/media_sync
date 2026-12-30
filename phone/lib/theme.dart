import 'package:flutter/material.dart';

/// نفس ألوان برنامج الذبائح.
class AppColors {
  static const green = Color(0xFF176B43);
  static const greenDark = Color(0xFF1B5E20);
  static const mint = Color(0xFF2E7D32);
  static const mintBg = Color(0xFFE8F0E9);
  static const bg = Color(0xFFF6F8F5);
  static const card = Color(0xFFFFFFFF);
  static const line = Color(0xFFDDE6DD);
  static const line2 = Color(0xFFD7E1D7);
  static const ink = Color(0xFF1C241C);
  static const muted = Color(0xFF6F7A72);
  static const hint = Color(0xFF8A9490);
  static const run = Color(0xFFE0A800);
  static const warn = Color(0xFF8A5A00);
  static const danger = Color(0xFFC62828);
}

ThemeData buildTheme() {
  final base = ThemeData.light(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.bg,
    colorScheme: ColorScheme.fromSeed(seedColor: AppColors.greenDark).copyWith(
      primary: AppColors.green,
      surface: AppColors.card,
    ),
    textTheme: base.textTheme.apply(
      fontFamily: 'Cairo',
      bodyColor: AppColors.ink,
      displayColor: AppColors.ink,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.card,
      foregroundColor: AppColors.ink,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: 'Cairo',
        fontSize: 19,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.green,
        foregroundColor: Colors.white,
        textStyle: const TextStyle(
          fontFamily: 'Cairo',
          fontSize: 15.5,
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
  );
}
