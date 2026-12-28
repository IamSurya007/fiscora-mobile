/// Fiscora spacing constants — use these instead of raw doubles.
class AppSpacing {
  AppSpacing._();

  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double gap = 12.0;
  static const double md = 16.0;
  static const double lg = 24.0;
  static const double xl = 32.0;

  /// Standard horizontal screen padding
  static const double screenPadding = 16.0;

  /// Space between two cards.
  static const double cardGap = 12.0;

  /// Space under the last item of a tab, so the floating nav bar, the add
  /// button and the fade above it never cover it.
  static const double navClearance = 144.0;

  /// Card internal padding
  static const double cardPadding = 16.0;

  /// The icon square of a row, and where a row's title starts.
  static const double rowIcon = 36.0;
  static const double rowIndent = cardPadding + rowIcon + gap;

  static const double cardRadius = 16.0;
  static const double sheetRadius = 20.0;
  static const double fieldRadius = 12.0;
  static const double iconRadius = 10.0;

  /// Content and sheet widths on tablets.
  static const double maxContentWidth = 600.0;
  static const double maxSheetWidth = 480.0;
}
