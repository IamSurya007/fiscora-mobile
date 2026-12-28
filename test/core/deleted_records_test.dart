import 'dart:io';

import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/repositories/isar_category_repository.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/repositories/isar_investment_repository.dart';
import 'package:fiscora/core/repositories/isar_loan_repository.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart' show sample, tx;
import '../test_isar.dart';
import 'sync/sync_test_fakes.dart';

/// A deleted record leaves its list at once, without waiting for another
/// record to change.
void main() {
  late Directory dir;
  setUp(() async {
    dir = await openTestIsar();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(FakeSyncApiClient());
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  Future<void> check(Stream<List<Object?>> list, Future<void> Function() delete) async {
    final seen = <int>[];
    final sub = list.listen((l) => seen.add(l.length));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(seen.last, 2);
    await delete();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(seen.last, 1);
    await sub.cancel();
  }

  test('transactions', () async {
    final repo = IsarExpenseRepository();
    for (final id in ['a', 'b']) {
      await repo.addExpense(tx(id, 10, 'Cafe', 'food'));
    }
    await check(repo.watchExpenses(), () => repo.deleteExpense('a'));
  });
  test('merchant rules', () async {
    final repo = IsarExpenseRepository();
    for (final m in ['Cafe', 'Metro']) {
      await repo.setMerchantRule(m, const CategorySelection('food'));
    }
    await check(repo.watchMerchantRules(), () => repo.deleteMerchantRule('Cafe'));
  });
  test('accounts', () async {
    final repo = IsarAccountRepository();
    for (final id in ['a', 'b']) {
      await repo.addAccount(Account(
          id: id, name: id, type: AccountType.bank_account, currentBalance: 0, colorValue: 1, createdAt: DateTime.utc(2026)));
    }
    await check(repo.watchAccounts(), () => repo.deleteAccount('a'));
  });
  test('loans', () async {
    final repo = IsarLoanRepository();
    for (final l in sample.loans.take(2)) {
      await repo.addLoan(l);
    }
    await check(repo.watchLoans(), () => repo.deleteLoan(sample.loans.first.id));
  });
  test('investments', () async {
    final repo = IsarInvestmentRepository();
    for (final i in sample.investments.take(2)) {
      await repo.addInvestment(i);
    }
    await check(repo.watchInvestments(), () => repo.deleteInvestment(sample.investments.first.id));
  });
  test('categories', () async {
    final repo = IsarCategoryRepository();
    for (final id in ['custom.a', 'custom.b']) {
      await repo.saveCategory(Category(
          id: id, name: id, iconKey: 'tag', color: 0xFF000000, kind: CategoryKind.expense, isSystem: false, sortOrder: 1));
    }
    await check(repo.watchUserCategories(),
        () => repo.deleteCustomCategory('custom.a', reassignTo: const CategorySelection('misc')));
  });
}
