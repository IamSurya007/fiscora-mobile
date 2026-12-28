import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fiscora/core/providers/repository_providers.dart';
import 'package:fiscora/core/repositories/i_account_repository.dart';
import 'package:fiscora/core/repositories/i_expense_repository.dart';
import 'package:fiscora/core/repositories/i_investment_repository.dart';
import 'package:fiscora/core/repositories/i_loan_repository.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/accounts/services/account_providers.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/services/expense_providers.dart';
import 'package:fiscora/features/investments/models/investment_model.dart';
import 'package:fiscora/features/investments/services/investment_providers.dart';
import 'package:fiscora/features/loans/models/loan_model.dart';
import 'package:fiscora/features/loans/services/loan_providers.dart';

import 'app_harness.dart';

/// Records kept in memory, by id. [writes] counts saves; with [fail] they fail.
class _Store<T> {
  final Map<String, T> rows;
  final _changes = StreamController<void>.broadcast();
  bool fail = false;
  int writes = 0;
  _Store(this.rows);

  Future<void> put(String id, T row) => _write(() => rows[id] = row);
  Future<void> remove(String id) => _write(() => rows.remove(id));

  Future<void> _write(void Function() change) async {
    // As slow as a real save, so that a second tap has time to land.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (fail) throw StateError('disk full');
    writes++;
    change();
    _changes.add(null);
  }

  Stream<List<T>> watch() async* {
    yield rows.values.toList();
    yield* _changes.stream.map((_) => rows.values.toList());
  }
}

class MemoryExpenses extends _Store<Expense> implements IExpenseRepository {
  final rules = <String, CategorySelection>{};
  final Map<String, Map<String, dynamic>> budget;
  MemoryExpenses(List<Expense> all, {Map<String, Map<String, dynamic>> budget = const {}})
    : budget = {...budget},
      super({for (final e in all) e.id: e});

  @override
  Stream<List<Expense>> watchExpenses() => watch();
  @override
  Future<void> addExpense(Expense e) => put(e.id, e);
  @override
  Future<void> updateExpense(Expense e) => put(e.id, e);
  @override
  Future<void> deleteExpense(String id) => remove(id);
  @override
  Future<Expense?> getActiveExpense(String id) async => rows[id];
  @override
  Future<void> approveExpenses(List<String> ids) async {
    for (final id in ids) {
      await put(id, rows[id]!.copyWith(needsReview: false));
    }
  }

  @override
  Stream<List<({String merchant, CategorySelection selection})>> watchMerchantRules() async* {
    yield [for (final r in rules.entries) (merchant: r.key, selection: r.value)];
  }

  @override
  Future<Set<String>> getAllExpenseIds() async => rows.keys.toSet();
  @override
  Future<List<Expense>> findExpensesNear({
    required double amount,
    required DateTime date,
    Duration window = const Duration(minutes: 3),
  }) async => [
    for (final e in rows.values)
      if ((e.amount - amount).abs() < 0.005 && e.date.difference(date).abs() <= window) e,
  ];
  @override
  Future<void> setMerchantRule(String merchant, CategorySelection to) =>
      _write(() => rules[merchant.toLowerCase()] = to);
  @override
  Future<CategorySelection?> getMerchantRule(String merchant) async => rules[merchant.toLowerCase()];
  @override
  Future<void> deleteMerchantRule(String merchant) => _write(() => rules.remove(merchant.toLowerCase()));
  @override
  Future<void> updateExpensesCategory(String merchant, CategorySelection to, {Set<String>? ids}) async {
    for (final e in rows.values.toList()) {
      if (e.merchant.toLowerCase() != merchant.toLowerCase() || !(ids?.contains(e.id) ?? true)) continue;
      await put(e.id, e.copyWith(categoryId: to.categoryId, subcategoryId: to.subcategoryId, needsReview: false));
    }
  }

  @override
  Future<Map<String, Map<String, dynamic>>> getBudgetForMonth(String month) async => {...budget};
  @override
  Future<void> setBudgetForMonth(String month, Map<String, Map<String, dynamic>> all) => _write(
    () => budget
      ..clear()
      ..addAll(all),
  );

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class MemoryLoans extends _Store<Loan> implements ILoanRepository {
  MemoryLoans(List<Loan> all) : super({for (final l in all) l.id: l});
  @override
  Stream<List<Loan>> watchLoans() => watch();
  @override
  Future<void> addLoan(Loan l) => put(l.id, l);
  @override
  Future<void> updateLoan(Loan l) => put(l.id, l);
  @override
  Future<void> updateLoanStatus(String id, String status) => put(id, rows[id]!.copyWith(status: status));
  @override
  Future<void> deleteLoan(String id) => remove(id);
}

class MemoryInvestments extends _Store<Investment> implements IInvestmentRepository {
  MemoryInvestments(List<Investment> all) : super({for (final i in all) i.id: i});
  @override
  Stream<List<Investment>> watchInvestments() => watch();
  @override
  Future<void> addInvestment(Investment i) => put(i.id, i);
  @override
  Future<void> updateInvestment(Investment i) => put(i.id, i);
  @override
  Future<void> deleteInvestment(String id) => remove(id);
}

class MemoryAccounts extends _Store<Account> implements IAccountRepository {
  MemoryAccounts(List<Account> all) : super({for (final a in all) a.id: a});

  /// What the balance was set to, by account.
  final balances = <String, double>{};

  @override
  Stream<List<Account>> watchAccounts() => watch();
  @override
  Future<void> addAccount(Account a) => put(a.id, a);
  // As in the real one, the balance only moves when it is given.
  @override
  Future<void> updateAccount(Account a, {double? balance}) async {
    if (!rows.containsKey(a.id)) throw StateError('removed');
    if (balance != null) balances[a.id] = balance;
    await put(a.id, a.copyWith(currentBalance: balance ?? rows[a.id]!.currentBalance));
  }
  @override
  Future<void> updateAccountBalance(String id, double value) async {
    if (!rows.containsKey(id)) throw StateError('removed');
    balances[id] = value;
    await put(id, rows[id]!.copyWith(currentBalance: value));
  }

  @override
  Future<Account?> getAccount(String id) async => rows[id];
  @override
  Future<List<Account>> getAccounts() async => rows.values.toList();
  @override
  Future<void> deleteAccount(String id) => remove(id);
  @override
  Future<bool> isRemoved(String id) async => !rows.containsKey(id);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A [World] that can be changed, for tests that save something.
class Memory {
  final MemoryExpenses expenses;
  final MemoryLoans loans;
  final MemoryInvestments investments;
  final MemoryAccounts accounts;
  Memory(World w)
    : expenses = MemoryExpenses(w.txs, budget: w.budget),
      loans = MemoryLoans(w.loans),
      investments = MemoryInvestments(w.investments),
      accounts = MemoryAccounts(w.accounts);

  List<Override> get overrides => [
    expenseRepositoryProvider.overrideWithValue(expenses),
    loanRepositoryProvider.overrideWithValue(loans),
    investmentRepositoryProvider.overrideWithValue(investments),
    accountRepositoryProvider.overrideWithValue(accounts),
    accountsStreamProvider.overrideWith((ref) => accounts.watchAccounts()),
    // The harness gives these fixed values; here they follow the records.
    expensesStreamProvider.overrideWith((ref) => expenses.watchExpenses()),
    loansStreamProvider.overrideWith((ref) => loans.watchLoans()),
    investmentsStreamProvider.overrideWith((ref) => investments.watchInvestments()),
    budgetProvider.overrideWith((ref) => expenses.getBudgetForMonth('all')),
  ];
}
