// Copyright (C) 2026 Analog Devices, Inc.
//
// SPDX short identifier: ADIBSD
import 'package:flutter/material.dart';

/// Dark navy dashboard palette, matching the reference stat-tile +
/// live-chart layout style.
class AppColors {
  static const background = Color(0xFF0B1A2E);
  static const panel = Color(0xFF102A43);
  static const gridLine = Color(0xFF1E3A5F);
  static const textPrimary = Color(0xFFE6EEF8);
  static const textSecondary = Color(0xFF7C92AD);

  static const accentBlue = Color(0xFF4FC3F7);
  static const accentRed = Color(0xFFEF5350);
  static const accentGreen = Color(0xFF66BB6A);
  static const accentPurple = Color(0xFFBA68C8);
  static const accentOrange = Color(0xFFFFA726);
}

ThemeData buildAppTheme() {
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: AppColors.background,
    colorScheme: const ColorScheme.dark(
      primary: AppColors.accentBlue,
      surface: AppColors.panel,
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: AppColors.textPrimary),
    ),
    useMaterial3: true,
  );
}
