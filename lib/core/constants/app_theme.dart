import 'package:flutter/material.dart';

import '../widgets/system_bars.dart';
import 'app_colors.dart';
import 'app_motion.dart';
import 'app_spacing.dart';
import 'app_text_styles.dart';

/// Largest system text size the layouts are designed (and tested) for.
const double maxTextScale = 1.4;

/// Under things that float: menus, the bottom bar, the add button.
const floatingShadow = [
  BoxShadow(color: Color(0x1A0D1B3E), blurRadius: 16, offset: Offset(0, 4)),
];

const _backdrop = Color(0x660D1B3E); // navy at 40%

/// Buttons look 36 high; the tap area around them stays 48.
ButtonStyle _button({
  required Color foreground,
  Color background = Colors.transparent,
  BorderSide side = BorderSide.none,
  double padding = 16,
  Size minimum = const Size(64, 36),
}) =>
    ButtonStyle(
      minimumSize: WidgetStatePropertyAll(minimum),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: padding, vertical: 6)),
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      elevation: const WidgetStatePropertyAll(0),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      side: WidgetStatePropertyAll(side),
      animationDuration: AppMotion.press,
      textStyle: WidgetStatePropertyAll(AppTextStyles.buttonText),
      iconSize: const WidgetStatePropertyAll(16),
      foregroundColor: _fades(foreground),
      iconColor: _fades(foreground),
      backgroundColor: _fades(background),
      overlayColor: WidgetStatePropertyAll(foreground.withValues(alpha: 0.08)),
    );

/// Disabled controls are the same colour at 40%.
WidgetStateProperty<Color> _fades(Color color) => WidgetStateProperty.resolveWith((s) =>
    s.contains(WidgetState.disabled) ? color.withValues(alpha: color.a * 0.4) : color);

final _primary = _button(foreground: Colors.white, background: AppColors.primaryNavy);
final _secondary = _button(
  foreground: AppColors.primaryNavy,
  background: AppColors.cardSurface,
  side: const BorderSide(color: AppColors.borderLight),
);
final _text = _button(foreground: AppColors.linkText, padding: 12, minimum: const Size(48, 36));

/// Red text, for a delete action.
final dangerTextButton = _button(foreground: AppColors.expenseRed, padding: 12, minimum: const Size(48, 36));

/// Solid red, only in the final confirmation.
final dangerButton = _button(foreground: Colors.white, background: AppColors.expenseRed);

/// Merge into a button inside a card: 32 high.
const smallButton = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(44, 32)),
  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 4)),
);

/// The save button at the foot of a sheet: 44 high, full width.
const sheetButton = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(double.infinity, 44)));

OutlineInputBorder _fieldBorder(Color color, [double width = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppSpacing.fieldRadius),
      gapPadding: 0,
      borderSide: BorderSide(color: color, width: width),
    );

ThemeData buildAppTheme() => ThemeData(
      useMaterial3: true,
      fontFamily: 'Inter',
      scaffoldBackgroundColor: AppColors.pageBackground,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primaryNavy,
        brightness: Brightness.light,
        surface: AppColors.cardSurface,
      ).copyWith(
        primary: AppColors.primaryNavy,
        onPrimary: Colors.white,
        secondaryContainer: AppColors.activeNavBg,
        onSecondaryContainer: AppColors.primaryNavy,
        onSurface: AppColors.primaryNavy,
        onSurfaceVariant: AppColors.textSecondary,
        outline: AppColors.fieldBorder,
        outlineVariant: AppColors.borderLight,
        error: AppColors.expenseRed,
        surfaceTint: Colors.transparent,
      ),
      textTheme: AppTextStyles.textTheme,
      iconTheme: const IconThemeData(color: AppColors.primaryNavy, size: 20),
      appBarTheme: AppBarTheme(
        toolbarHeight: 56,
        backgroundColor: AppColors.pageBackground,
        foregroundColor: AppColors.primaryNavy,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 4,
        actionsPadding: const EdgeInsets.only(right: 4),
        iconTheme: const IconThemeData(color: AppColors.primaryNavy, size: 20),
        actionsIconTheme: const IconThemeData(color: AppColors.primaryNavy, size: 20),
        systemOverlayStyle: barsOnLight,
        titleTextStyle: AppTextStyles.h2,
      ),
      filledButtonTheme: FilledButtonThemeData(style: _primary),
      elevatedButtonTheme: ElevatedButtonThemeData(style: _primary),
      outlinedButtonTheme: OutlinedButtonThemeData(style: _secondary),
      textButtonTheme: TextButtonThemeData(style: _text),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size(44, 44)),
          // Room for the 32 profile picture inside the same 44.
          padding: WidgetStatePropertyAll(EdgeInsets.all(6)),
          iconSize: WidgetStatePropertyAll(20),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.cardSurface,
        isDense: true,
        hintStyle: AppTextStyles.bodySecondary,
        labelStyle: AppTextStyles.bodySecondary,
        helperStyle: AppTextStyles.caption,
        helperMaxLines: 3,
        errorStyle: AppTextStyles.caption.copyWith(color: AppColors.expenseRed),
        errorMaxLines: 3,
        prefixStyle: AppTextStyles.bodyMedium,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: _fieldBorder(AppColors.fieldBorder),
        enabledBorder: _fieldBorder(AppColors.fieldBorder),
        disabledBorder: _fieldBorder(AppColors.borderLight),
        focusedBorder: _fieldBorder(AppColors.linkText, 2),
        errorBorder: _fieldBorder(AppColors.expenseRed),
        focusedErrorBorder: _fieldBorder(AppColors.expenseRed, 2),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        side: const BorderSide(color: AppColors.fieldBorder, width: 1.5),
        fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.primaryNavy : Colors.transparent),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? AppColors.primaryNavy : AppColors.fieldBorder),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.cardSurface,
        barrierColor: _backdrop,
        elevation: 24,
        shadowColor: const Color(0x2E0D1B3E),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.sheetRadius)),
        titleTextStyle: AppTextStyles.h2,
        contentTextStyle: AppTextStyles.bodySecondary,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.cardSurface,
        modalBarrierColor: _backdrop,
        elevation: 0,
        modalElevation: 0,
        constraints: BoxConstraints(maxWidth: AppSpacing.maxSheetWidth),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppSpacing.sheetRadius)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.cardSurface,
        elevation: 8,
        shadowColor: const Color(0x4D0D1B3E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        textStyle: AppTextStyles.bodyMedium,
        labelTextStyle: WidgetStatePropertyAll(AppTextStyles.bodyMedium),
        iconColor: AppColors.textSecondary,
        iconSize: 20,
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: AppColors.cardSurface,
        headerBackgroundColor: AppColors.cardSurface,
        headerForegroundColor: AppColors.primaryNavy,
        headerHeadlineStyle: AppTextStyles.h1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.sheetRadius)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: AppColors.primaryNavy,
        actionTextColor: Colors.white,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        contentTextStyle: AppTextStyles.bodyMedium.copyWith(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.borderLight, thickness: 1, space: 1),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.primaryNavy,
        foregroundColor: Colors.white,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: CircleBorder(),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.primaryNavy,
        linearTrackColor: AppColors.inputFill,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: AppColors.textSecondary,
        titleTextStyle: AppTextStyles.h3,
        subtitleTextStyle: AppTextStyles.caption,
      ),
      cardTheme: const CardThemeData(
        color: AppColors.cardSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(AppSpacing.cardRadius))),
      ),
    );
