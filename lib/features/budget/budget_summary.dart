import '../../core/utils/dates.dart';
import '../expenses/models/expense_model.dart';
import '../expenses/models/ledger_rules.dart';

/// Spending against the limit of one parent category.
class BudgetLine {
  final String categoryId;
  final double spent;

  /// 0 means tracked without a limit.
  final double limit;

  /// Spending per subcategory, largest first. Payments filed under the category
  /// itself carry its own id. Split and spread payments are left out: see [rest].
  final List<(String, double)> parts;
  const BudgetLine({required this.categoryId, required this.spent, required this.limit, this.parts = const []});

  /// Share of the limit used; null without a limit.
  double? get share => limit > 0 ? spent / limit : null;

  // Whole paise, so 100% is not "over" because of a rounding error.
  double get overBy => limit > 0 ? ((spent - limit) * 100).round() / 100 : 0;
  bool get isOver => overBy > 0;
  bool get isUsedUp => limit > 0 && overBy == 0;
  bool get isNear => !isOver && !isUsedUp && (share ?? 0) >= 0.8;

  /// What can still be spent; below zero when over. Only with a limit.
  double get left => -overBy;

  /// Split or spread payments: what [parts] do not explain.
  double get rest => ((spent - parts.fold(0.0, (s, p) => s + p.$2)) * 100).round() / 100;
}

/// A month's budgets, as the Budget tab and the month review show them.
class BudgetSummary {
  /// Sorted by share used, largest first; categories without a limit last.
  final List<BudgetLine> lines;

  /// Spending in categories that have no budget at all.
  final double unbudgeted;
  final double income;
  const BudgetSummary({required this.lines, required this.unbudgeted, required this.income});

  double get limit => lines.fold(0, (s, l) => s + l.limit);

  /// Only categories with a limit: spending that is just tracked must not lower
  /// what is left of the others.
  double get spent => _spent((l) => l.limit > 0);

  /// Spending in categories tracked without a limit.
  double get tracked => _spent((l) => l.limit <= 0);
  double get left => ((limit - spent) * 100).round() / 100;
  double get leftFromIncome => ((income - spent - tracked - unbudgeted) * 100).round() / 100;

  double _spent(bool Function(BudgetLine) test) => lines.where(test).fold(0, (s, l) => s + l.spent);

  factory BudgetSummary.of(Iterable<Expense> expenses, Map<String, Map<String, dynamic>> budget, DateTime month) {
    final spent = <String, double>{};
    final parts = <String, Map<String, double>>{};
    var income = 0.0;
    for (final e in expenses) {
      if (e.countsAsPersonalIncome && inMonth(e.date, month)) income -= e.amount;
      // Split and spread transactions, possibly paid in earlier months, count
      // their share.
      for (final MapEntry(:key, :value) in e.budgetPartsFor(month).entries) {
        spent[key] = (spent[key] ?? 0) + value;
        if (e.splits.isEmpty && e.spreadMonths <= 1) {
          final subs = parts.putIfAbsent(key, () => {});
          final id = e.subcategoryId.isEmpty ? key : e.subcategoryId;
          subs[id] = (subs[id] ?? 0) + value;
        }
      }
    }
    final lines = [
      for (final MapEntry(:key, :value) in budget.entries)
        BudgetLine(
          categoryId: key,
          spent: spent[key] ?? 0,
          limit: (value['limit'] as num?)?.toDouble() ?? 0,
          parts: [for (final p in (parts[key] ?? const {}).entries) (p.key, p.value)]..sort((a, b) => b.$2.compareTo(a.$2)),
        ),
    ]..sort((a, b) {
        final byShare = (b.share ?? -1).compareTo(a.share ?? -1);
        return byShare != 0 ? byShare : b.spent.compareTo(a.spent);
      });
    return BudgetSummary(
      lines: lines,
      unbudgeted: spent.entries.where((e) => !budget.containsKey(e.key)).fold(0, (s, e) => s + e.value),
      income: income,
    );
  }
}

/// Spending in one parent category in [month], as budgets count it.
double spentIn(Iterable<Expense> expenses, String categoryId, DateTime month) =>
    expenses.fold(0.0, (s, e) => s + (e.budgetPartsFor(month)[categoryId] ?? 0));

/// Where [month] stands today, in Indian time. Null for any other month.
({int day, int days, int left})? monthProgress(DateTime month) {
  final today = istToday();
  if (month.year != today.year || month.month != today.month) return null;
  final days = DateTime.utc(month.year, month.month + 1, 0).day;
  return (day: today.day, days: days, left: days - today.day + 1);
}
