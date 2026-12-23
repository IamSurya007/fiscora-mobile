import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/repositories/i_expense_repository.dart';
import '../../categories/models/category.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';

/// Real-time stream of all expenses, newest first.
final expensesStreamProvider = StreamProvider<List<Expense>>((ref) {
  return ref.watch(expenseRepositoryProvider).watchExpenses();
});

/// Merchant rules learned from "Update All" and explicit category choices.
final merchantRulesProvider =
    StreamProvider<List<({String merchant, CategorySelection selection})>>((ref) {
  return ref.watch(expenseRepositoryProvider).watchMerchantRules();
});

/// Auto-captured transactions waiting for the user to confirm them, newest first.
final reviewQueueProvider = Provider<List<Expense>>((ref) {
  final expenses = ref.watch(expensesStreamProvider).valueOrNull ?? const [];
  return expenses.where((e) => e.needsReview).toList();
});

/// Budget category limits — loaded from persistent key so limits carry over every month.
final budgetProvider =
    FutureProvider<Map<String, Map<String, dynamic>>>((ref) async {
  return ref.watch(expenseRepositoryProvider).getBudgetForMonth('all');
});

/// Mutates expenses via [IExpenseRepository].
class ExpenseNotifier extends StateNotifier<AsyncValue<void>> {
  ExpenseNotifier(this._repo) : super(const AsyncValue.data(null));

  final IExpenseRepository _repo;

  Future<void> addExpense(Expense expense) async {
    try {
      await _repo.addExpense(expense);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> updateExpense(Expense expense) async {
    try {
      await _repo.updateExpense(expense);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> deleteMerchantRule(String merchant) async {
    await _repo.deleteMerchantRule(merchant);
  }

  Future<void> approveExpenses(List<String> ids) async {
    await _repo.approveExpenses(ids);
  }

  Future<void> deleteExpense(String id) async {
    await _repo.deleteExpense(id);
  }

  Future<void> setMerchantRule(String merchant, CategorySelection selection) async {
    try {
      await _repo.setMerchantRule(merchant, selection);
    } catch (_) {}
  }

  Future<void> updateExpensesCategory(String merchant, CategorySelection selection) async {
    state = const AsyncValue.loading();
    try {
      await _repo.updateExpensesCategory(merchant, selection);
      state = const AsyncValue.data(null);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> updateBudgetLimit(String category, double limit) async {
    state = const AsyncValue.loading();
    try {
      // Use 'all' key so limits persist across months
      const month = 'all';
      final currentBudget = await _repo.getBudgetForMonth(month);

      final updatedCategoryData = Map<String, dynamic>.from(currentBudget[category] ?? {'spent': 0.0});
      updatedCategoryData['limit'] = limit;

      currentBudget[category] = updatedCategoryData;
      await _repo.setBudgetForMonth(month, currentBudget);
      state = const AsyncValue.data(null);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> deleteBudgetCategory(String category) async {
    state = const AsyncValue.loading();
    try {
      const month = 'all';
      final currentBudget = await _repo.getBudgetForMonth(month);
      currentBudget.remove(category);
      await _repo.setBudgetForMonth(month, currentBudget);
      state = const AsyncValue.data(null);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }
}

final expenseNotifierProvider =
    StateNotifierProvider<ExpenseNotifier, AsyncValue<void>>((ref) {
  return ExpenseNotifier(ref.watch(expenseRepositoryProvider));
});

/// Computed: personal income (credits, excluding transfers and business) for the current month.
final monthlyIncomeProvider = Provider<double>((ref) {
  final expenses = ref.watch(expensesStreamProvider).valueOrNull ?? [];
  final now = DateTime.now();
  return expenses
      .where((e) => e.date.year == now.year && e.date.month == now.month)
      .where((e) => e.countsAsPersonalIncome) // business revenue excluded
      .fold(0.0, (sum, e) => sum + e.amount.abs());
});

/// Computed: personal counted spends for the current month (excludes transfers, business and isCountedAsSpend=false).
final monthlyExpensesProvider = Provider<double>((ref) {
  final expenses = ref.watch(expensesStreamProvider).valueOrNull ?? [];
  final now = DateTime.now();
  return expenses
      .where((e) => e.date.year == now.year && e.date.month == now.month)
      .where((e) => e.countsAsPersonalSpend)
      .fold(0.0, (sum, e) => sum + e.amount);
});

/// Computed: income minus spends this month (positive = surplus).
final monthlyLeftProvider = Provider<double>((ref) {
  final income = ref.watch(monthlyIncomeProvider);
  final spends = ref.watch(monthlyExpensesProvider);
  return income - spends;
});

/// Computed: this month's transactions behind the income and spend totals (no
/// transfers, business or "don't count" entries).
final monthlyTransactionCountProvider = Provider<int>((ref) {
  final expenses = ref.watch(expensesStreamProvider).valueOrNull ?? [];
  final now = DateTime.now();
  return expenses
      .where((e) => e.date.year == now.year && e.date.month == now.month)
      .where((e) => e.countsAsPersonalSpend || e.countsAsPersonalIncome)
      .length;
});
