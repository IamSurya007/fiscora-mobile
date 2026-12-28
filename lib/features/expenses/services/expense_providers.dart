import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/repositories/i_expense_repository.dart';
import '../../../core/utils/dates.dart';
import '../../accounts/services/account_providers.dart';
import '../../categories/models/category.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';
import 'category_move.dart';
import 'pending_deletes.dart';

/// Real-time stream of all expenses, newest first.
final expensesStreamProvider = StreamProvider<List<Expense>>((ref) {
  return ref.watch(expenseRepositoryProvider).watchExpenses();
});

/// What lists and totals show: everything except rows waiting to be deleted,
/// so Undo brings back the row and its amount together.
final visibleExpensesProvider = Provider<AsyncValue<List<Expense>>>((ref) {
  final hidden = ref.watch(pendingDeletesProvider);
  final all = ref.watch(expensesStreamProvider);
  if (hidden.isEmpty) return all;
  return all.whenData((list) => list.where((e) => !hidden.contains(e.id)).toList());
});

/// The account to start a new entry with: that of the last one added by hand,
/// or the first account.
final lastUsedAccountProvider = Provider<String?>((ref) {
  final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
  Expense? last;
  for (final e in ref.watch(expensesStreamProvider).valueOrNull ?? const <Expense>[]) {
    if (e.source != 'manual' || !accounts.any((a) => a.id == e.accountId)) continue;
    if (last == null || e.createdAt.isAfter(last.createdAt)) last = e;
  }
  return last?.accountId ?? accounts.firstOrNull?.id;
});

/// Asks the Transactions tab to show something, e.g. from a detail sheet. The
/// app shell opens the tab, the tab takes the request.
typedef TransactionsRequest = ({String? search, String? categoryId, DateTime? month});
final transactionsRequestProvider = StateProvider<TransactionsRequest?>((ref) => null);

/// Merchant rules learned from "Update All" and explicit category choices.
final merchantRulesProvider =
    StreamProvider<List<({String merchant, CategorySelection selection})>>((ref) {
  return ref.watch(expenseRepositoryProvider).watchMerchantRules();
});

/// Auto-captured transactions waiting for the user to confirm them, newest first.
final reviewQueueProvider = Provider<List<Expense>>((ref) {
  final expenses = ref.watch(visibleExpensesProvider).valueOrNull ?? const [];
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

  /// Whether it was saved, so a form can stay open and say so when it wasn't.
  Future<bool> addExpense(Expense expense) async {
    try {
      await _repo.addExpense(expense);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> updateExpense(Expense expense) async {
    try {
      await _repo.updateExpense(expense);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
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

  Future<bool> setMerchantRule(String merchant, CategorySelection selection) async {
    try {
      await _repo.setMerchantRule(merchant, selection);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateExpensesCategory(String merchant, CategorySelection selection, {Set<String>? ids}) async {
    state = const AsyncValue.loading();
    try {
      await _repo.updateExpensesCategory(merchant, selection, ids: ids);
      state = const AsyncValue.data(null);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  /// Files [e] under [to], confirms it, and remembers the merchant for later
  /// payments. Null if it could not be saved.
  Future<CategoryMove?> moveCategory(Expense e, CategorySelection to) async {
    final merchant = e.merchant.trim();
    CategorySelection? rule;
    if (merchant.isNotEmpty) {
      try {
        rule = await _repo.getMerchantRule(merchant);
      } catch (_) {
        return null;
      }
    }
    final moved = e.copyWith(categoryId: to.categoryId, subcategoryId: to.subcategoryId, needsReview: false);
    if (!await updateExpense(moved)) return null;
    final saved = merchant.isNotEmpty && await setMerchantRule(merchant, to);
    return CategoryMove(to: to, before: [e], merchant: merchant, ruleBefore: rule, ruleSaved: saved);
  }

  /// Moves [others], payments at the same merchant, as well.
  Future<CategoryMove?> moveOthers(CategoryMove move, List<Expense> others) async {
    final ok = await updateExpensesCategory(move.merchant, move.to, ids: {for (final o in others) o.id});
    return ok ? move.withOthers(others) : null;
  }

  /// Puts back the categories, the review marks and the merchant's rule.
  /// Anything else changed in the meantime stays.
  Future<bool> undoMove(CategoryMove move) async {
    try {
      for (final old in move.before) {
        final now = await _repo.getActiveExpense(old.id);
        if (now == null) continue;
        await _repo.updateExpense(now.copyWith(
          categoryId: old.categoryId,
          subcategoryId: old.subcategoryId,
          needsReview: old.needsReview,
        ));
      }
      if (move.ruleSaved) {
        final rule = move.ruleBefore;
        rule == null ? await _repo.deleteMerchantRule(move.merchant) : await _repo.setMerchantRule(move.merchant, rule);
      }
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> updateBudgetLimit(String category, double limit) async {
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
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }

  Future<bool> deleteBudgetCategory(String category) async {
    state = const AsyncValue.loading();
    try {
      const month = 'all';
      final currentBudget = await _repo.getBudgetForMonth(month);
      currentBudget.remove(category);
      await _repo.setBudgetForMonth(month, currentBudget);
      state = const AsyncValue.data(null);
      return true;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      return false;
    }
  }
}

final expenseNotifierProvider =
    StateNotifierProvider<ExpenseNotifier, AsyncValue<void>>((ref) {
  return ExpenseNotifier(ref.watch(expenseRepositoryProvider));
});

/// Computed: personal income (credits, excluding transfers and business) for the current month.
final monthlyIncomeProvider = Provider<double>((ref) {
  final expenses = ref.watch(visibleExpensesProvider).valueOrNull ?? [];
  final month = currentMonth();
  return expenses
      .where((e) => inMonth(e.date, month))
      .where((e) => e.countsAsPersonalIncome) // business revenue excluded
      .fold(0.0, (sum, e) => sum + e.amount.abs());
});

/// Computed: personal counted spends for the current month (excludes transfers, business and isCountedAsSpend=false).
final monthlyExpensesProvider = Provider<double>((ref) {
  final expenses = ref.watch(visibleExpensesProvider).valueOrNull ?? [];
  final month = currentMonth();
  return expenses
      .where((e) => inMonth(e.date, month))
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
  final expenses = ref.watch(visibleExpensesProvider).valueOrNull ?? [];
  final month = currentMonth();
  return expenses
      .where((e) => inMonth(e.date, month))
      .where((e) => e.countsAsPersonalSpend || e.countsAsPersonalIncome)
      .length;
});
