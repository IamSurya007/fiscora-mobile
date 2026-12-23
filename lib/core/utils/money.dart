import 'package:intl/intl.dart';

/// Rupee amounts with Indian grouping: "1,23,456", or "1,23,456.75" when there
/// are paise. Dropping the paise made lists not add up to their own total and
/// differ from the web app by a rupee.
class MoneyFormat {
  const MoneyFormat();

  static final _whole = NumberFormat('#,##,##0', 'en_IN');
  static final _paise = NumberFormat('#,##,##0.00', 'en_IN');

  String format(num value) {
    // Adding zero turns -0.0 into 0.0.
    final v = (value * 100).round() / 100 + 0.0;
    return v == v.truncateToDouble() ? _whole.format(v) : _paise.format(v);
  }
}

/// "₹1,250" or "-₹1,250".
String formatInr(num value) {
  final text = const MoneyFormat().format(value.abs());
  return value < 0 && text != '0' ? '-₹$text' : '₹$text';
}
