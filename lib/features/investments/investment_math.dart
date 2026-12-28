import 'dart:math' as math;

/// SIP/MF: monthly compounding, contributions at the start of each month.
/// RD: the simple-interest approximation banks quote for monthly deposits.
double investmentMaturityValue({
  required String type,
  required double monthly,
  required int months,
  required double annualRatePct,
}) {
  if (monthly <= 0 || months <= 0) return 0;
  final r = annualRatePct / (12 * 100);
  if (r == 0) return monthly * months;
  if (type == 'SIP' || type == 'MF') {
    return monthly * ((math.pow(1 + r, months) - 1) / r) * (1 + r);
  }
  return monthly * months * (1 + r * (months + 1) / 2);
}

/// The yearly rate that gives [maturity], for records that only keep the
/// result. Null when there is none between 0 and 100%.
double? investmentRate({
  required String type,
  required double monthly,
  required int months,
  required double maturity,
}) {
  double at(double rate) =>
      investmentMaturityValue(type: type, monthly: monthly, months: months, annualRatePct: rate);
  if (monthly <= 0 || months <= 0 || maturity < at(0) || maturity > at(100)) return null;
  var low = 0.0;
  var high = 100.0;
  for (var i = 0; i < 40; i++) {
    final mid = (low + high) / 2;
    if (at(mid) < maturity) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return (high * 100).round() / 100;
}

/// Adds months without rolling over: 31 Jan + 1 month = 28/29 Feb, not 3 Mar.
DateTime addMonthsClamped(DateTime d, int months) {
  final target = DateTime(d.year, d.month + months, 1);
  final lastDay = DateTime(target.year, target.month + 1, 0).day;
  return DateTime(target.year, target.month, d.day > lastDay ? lastDay : d.day);
}
