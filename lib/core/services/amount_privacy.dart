import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/money.dart';

/// "Hide amounts" privacy mode for using the app in public or sharing the
/// screen. Toggled from Home; lasts until the app is closed.
final hideAmountsProvider = StateProvider<bool>((ref) => false);

const amountMask = '₹ ••••';
const percentMask = '••%';

/// [formatted] (e.g. "₹12,000"), or a mask while amounts are hidden.
String maskAmount(bool hidden, String formatted) => hidden ? amountMask : formatted;

/// Share of a budget or gain, which would give the amount away.
String maskPercent(bool hidden, String formatted) => hidden ? percentMask : formatted;

/// [text] as a screen reader should say it: never dots, never the amount.
String spokenAmounts(String text) =>
    text.replaceAll(amountMask, 'Amount hidden').replaceAll(percentMask, 'Percentage hidden');

final _amount = RegExp(r'[-+]?\s*(?:₹|\bRs\.?|\bINR)\s*[-+]?\s*[\d,]+(?:\.\d+)?(?:\s*(?:lakhs?|crores?|lacs?|L|Cr|K)\b)?', caseSensitive: false);

/// Masks every rupee amount inside free text, such as a saved AI answer or a
/// note.
String maskAmountsIn(bool hidden, String text) => hidden ? text.replaceAll(_amount, amountMask) : text;

/// Formats amounts for one screen, hidden or not.
class Money {
  final bool hidden;
  const Money(this.hidden);

  String call(num value) => maskAmount(hidden, formatInr(value));
  String percent(String formatted) => maskPercent(hidden, formatted);
}

/// `ref.watch(moneyProvider)(1250)` gives "₹1,250", or the mask.
final moneyProvider = Provider<Money>((ref) => Money(ref.watch(hideAmountsProvider)));
