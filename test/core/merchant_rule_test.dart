import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/collections/category_rule_collection.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/categories/models/category.dart';

import '../support/app_harness.dart';
import '../test_isar.dart';
import 'sync/sync_test_fakes.dart';

void main() {
  late Directory dir;
  late IsarExpenseRepository repo;

  setUp(() async {
    dir = await openTestIsar();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(FakeSyncApiClient());
    repo = IsarExpenseRepository();
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  const food = CategorySelection('food', '');
  const groceries = CategorySelection('groceries', '');

  // Undoing the first rule for a merchant deletes it. The server never brings a
  // deleted record back, so setting it again must make a new one.
  test('a rule that was forgotten and set again is a new record', () async {
    await repo.setMerchantRule('BigBasket', food);
    await repo.deleteMerchantRule('bigbasket');
    expect(await repo.getMerchantRule('BigBasket'), isNull);

    await repo.setMerchantRule('BigBasket', groceries);
    expect((await repo.getMerchantRule('BIGBASKET'))!.categoryId, 'groceries');
    final rows = IsarDatabase.instance.isar.categoryRuleCollections.where().findAll();
    expect(rows.map((r) => r.clientId).toSet(), hasLength(2));
    expect(rows.where((r) => !r.isDeleted), hasLength(1));

    // Forgetting it once more works on the live one.
    await repo.deleteMerchantRule('BigBasket');
    expect(await repo.getMerchantRule('BigBasket'), isNull);
  });

  test('moving the others touches only the given payments', () async {
    for (final id in ['a', 'b', 'c']) {
      await repo.addExpense(tx(id, 100, 'BigBasket', 'groceries', review: id == 'c'));
    }
    await repo.updateExpensesCategory('BigBasket', food, ids: {'a', 'c'});
    expect((await repo.getActiveExpense('a'))!.categoryId, 'food');
    expect((await repo.getActiveExpense('b'))!.categoryId, 'groceries');
    expect((await repo.getActiveExpense('c'))!.categoryId, 'food');
  });
}
