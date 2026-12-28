import '../../core/utils/dates.dart';
import 'investment_math.dart';
import 'models/investment_model.dart';

/// Kinds of investment, as on the web.
const investmentTypes = {
  'RD': 'Recurring deposit',
  'SIP': 'SIP',
  'MF': 'Mutual fund',
  'FD': 'Fixed deposit',
  'PPF': 'PPF',
  'OTHER': 'Other',
};

/// What a card can truthfully say about an investment. The layout follows from
/// whether there is a monthly amount, never from the type alone: a fund made
/// on the web may be a single payment.
enum InvestmentCase { deposit, recurringDeposit, plan, oneTimeValue }

extension InvestmentFacts on Investment {
  String get kind => type.toUpperCase();
  String get typeLabel => investmentTypes[kind] ?? type;

  /// SIPs and funds: worth whatever the market says.
  bool get isMarket => kind == 'SIP' || kind == 'MF';
  bool get isMonthly => monthlyAmount > 0;

  InvestmentCase get layout => isMonthly
      ? (kind == 'RD' ? InvestmentCase.recurringDeposit : InvestmentCase.plan)
      : currentValue != null
          ? InvestmentCase.oneTimeValue
          : InvestmentCase.deposit;

  int get daysLeft => daysUntil(maturityDate);
  bool get isMatured => daysLeft <= 0;

  /// Instalment dates from the start up to today. An instalment on the 31st
  /// falls on the last day of a shorter month.
  int get monthsSoFar {
    final start = istDay(startDate);
    final today = istToday();
    if (today.isBefore(start)) return 0;
    var n = (today.year - start.year) * 12 + today.month - start.month;
    final due = addMonthsClamped(DateTime(start.year, start.month, start.day), n);
    if (due.day <= today.day) n++;
    return durationMonths > 0 && n > durationMonths ? durationMonths : n;
  }

  /// What was paid in if no month was missed. The app does not record the
  /// single payments, so it never says more than that.
  double get expectedPaidIn => monthlyAmount * monthsSoFar;

  /// How far along it is: months for a monthly plan, days for one payment.
  double get timeFraction {
    if (isMonthly) return durationMonths > 0 ? monthsSoFar / durationMonths : 0;
    final total = istDay(maturityDate).difference(istDay(startDate)).inDays;
    if (total <= 0) return 1;
    return (istToday().difference(istDay(startDate)).inDays / total).clamp(0.0, 1.0);
  }

  /// "2 yr 2 mo", "5 mo", "19 days".
  String get timeLeft {
    final today = istToday();
    final end = istDay(maturityDate);
    var months = (end.year - today.year) * 12 + end.month - today.month;
    if (addMonthsClamped(DateTime(today.year, today.month, today.day), months).day > end.day) months--;
    if (months < 1) return '$daysLeft day${daysLeft == 1 ? '' : 's'}';
    return [if (months >= 12) '${months ~/ 12} yr', if (months % 12 > 0) '${months % 12} mo'].join(' ');
  }

  /// Null when nobody entered what it will pay out.
  double? get knownMaturityAmount => maturityAmount > 0 && maturityAmount != principal ? maturityAmount : null;

  /// The yearly rate behind the estimate of a SIP or fund; null when none was
  /// entered.
  double? get estimateRate {
    if (!isMarket || !isMonthly) return null;
    final rate = investmentRate(type: kind, monthly: monthlyAmount, months: durationMonths, maturity: maturityAmount);
    return rate == null || rate <= 0 ? null : rate;
  }
}

/// The figures above the list. No grand total: deposits, plans and market
/// values do not add up to a true one.
class InvestmentTotals {
  final double inDeposits;
  final double monthly;
  final Investment? nextToMature;
  const InvestmentTotals({required this.inDeposits, required this.monthly, this.nextToMature});

  factory InvestmentTotals.of(Iterable<Investment> all) {
    final running = all.where((i) => !i.isMatured).toList()..sort((a, b) => a.maturityDate.compareTo(b.maturityDate));
    return InvestmentTotals(
      inDeposits: running.where((i) => i.layout == InvestmentCase.deposit).fold(0, (s, i) => s + i.principal),
      monthly: running.fold(0, (s, i) => s + i.monthlyAmount),
      nextToMature: running.where((i) => !i.isMarket).firstOrNull,
    );
  }
}
