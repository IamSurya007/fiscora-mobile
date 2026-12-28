import 'package:flutter/material.dart';
import 'app_colors.dart';

/// Fiscora typography — the bundled Inter font, weights 400, 500 and 600 only.
/// Roles and sizes are in design/DESIGN.md 3.2.
class AppTextStyles {
  AppTextStyles._();

  static const String _family = 'Inter';

  // Letter spacing is always set: left out, Material's own +0.25 to +0.5
  // leaks in and long names shorten early.
  static TextStyle _style(
    double size,
    double line,
    FontWeight weight, {
    Color color = AppColors.primaryNavy,
    double letterSpacing = 0,
  }) =>
      TextStyle(
        fontFamily: _family,
        fontSize: size,
        height: line / size,
        fontWeight: weight,
        color: color,
        letterSpacing: letterSpacing,
        fontFeatures: const [FontFeature.tabularFigures()],
        leadingDistribution: TextLeadingDistribution.even,
      );

  /// The one main number of a screen.
  static TextStyle get balanceLarge => _style(32, 38, FontWeight.w600, letterSpacing: -0.64);
  static TextStyle get balanceMedium => h1;

  /// Page title of a tab.
  static TextStyle get h1 => _style(22, 28, FontWeight.w600, letterSpacing: -0.22);

  /// Sheet, dialog and pushed screen title.
  static TextStyle get h2 => _style(17, 24, FontWeight.w600);

  /// Row title and row amount.
  static TextStyle get h3 => _style(15, 20, FontWeight.w500);
  static TextStyle get statValue => _style(15, 20, FontWeight.w600);

  static TextStyle get bodyMedium => _style(14, 20, FontWeight.w400);
  static TextStyle get bodySecondary => _style(14, 20, FontWeight.w400, color: AppColors.textSecondary);
  static TextStyle get buttonText => _style(14, 20, FontWeight.w500);

  static TextStyle get label => _style(13, 18, FontWeight.w400, color: AppColors.textSecondary);

  /// Card titles, field labels and chips.
  static TextStyle get labelMedium => _style(13, 18, FontWeight.w500, color: AppColors.textSecondary);

  static TextStyle get caption => _style(12, 16, FontWeight.w400, color: AppColors.textSecondary);
  static TextStyle get captionMedium => _style(12, 16, FontWeight.w500, color: AppColors.textSecondary);

  static TextStyle navLabel({required bool selected}) => _style(
        10,
        13,
        selected ? FontWeight.w600 : FontWeight.w500,
        color: selected ? AppColors.primaryNavy : AppColors.textSecondary,
      );

  /// Every Material role, so no default weight or spacing leaks in.
  static TextTheme get textTheme => TextTheme(
        displayLarge: balanceLarge,
        displayMedium: balanceLarge,
        displaySmall: balanceLarge,
        headlineLarge: h1,
        headlineMedium: h1,
        headlineSmall: h1,
        titleLarge: h2,
        titleMedium: h3,
        titleSmall: labelMedium,
        bodyLarge: bodyMedium,
        bodyMedium: bodyMedium,
        bodySmall: caption,
        labelLarge: buttonText,
        labelMedium: labelMedium,
        labelSmall: caption,
      );
}
