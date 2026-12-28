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

/// What the user typed as an amount: "1,23,456.50" is 123456.5. Null for
/// anything that is not a plain positive number, so that bad text is refused
/// instead of being saved as 0.
double? parseAmount(String text) {
  final t = text.replaceAll(RegExp(r'[\s,₹]'), '');
  if (!RegExp(r'^(\d+(\.\d*)?|\.\d+)$').hasMatch(t)) return null;
  final v = double.parse(t);
  // Beyond this a double no longer holds every paisa.
  if (v > 999999999999) return null;
  return (v * 100).round() / 100;
}

/// [value] as it is shown in an amount field: "1,500.50", or "1,500".
String amountInput(num value) => const MoneyFormat().format(value);

/// Adds Indian commas to a number that is being typed: "123456.5" gives
/// "1,23,456.5". Anything that is not a number is left as it is, so that saving
/// can refuse it with a message.
String groupTyped(String text) {
  final t = text.replaceAll(RegExp(r'[\s,₹]'), '');
  final m = RegExp(r'^(-?)(\d+)(\.\d*)?$').firstMatch(t);
  if (m == null) return text;
  final digits = m[2]!.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final head = digits.length > 3 ? digits.substring(0, digits.length - 3) : '';
  final tail = digits.substring(head.length);
  final grouped = head.replaceAllMapped(RegExp(r'\d(?=(\d\d)+$)'), (d) => '${d[0]},');
  return '${m[1]}${head.isEmpty ? '' : '$grouped,'}$tail${m[3] ?? ''}';
}

/// A percentage without needless zeros: "7", "8.5", "8.125".
String amountRate(double rate) => rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : rate.toString();

/// What the user typed as a yearly rate; null for anything but a plain
/// number from 0 to 200.
double? parseRate(String text) {
  final t = text.replaceAll(RegExp(r'[\s%]'), '');
  if (!RegExp(r'^(\d+(\.\d*)?|\.\d+)$').hasMatch(t)) return null;
  final v = double.parse(t);
  return v > 200 ? null : v;
}

/// [parseAmount] for a balance, which may be below zero.
double? parseSignedAmount(String text) {
  final t = text.trim();
  if (!t.startsWith('-')) return parseAmount(t);
  final v = parseAmount(t.substring(1));
  return v == null ? null : -v;
}
