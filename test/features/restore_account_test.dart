import 'dart:io';

import 'package:fiscora/core/providers/repository_providers.dart';
import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/accounts/presentation/widgets/removed_accounts_sheet.dart';
import 'package:fiscora/features/accounts/services/account_providers.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/services/expense_providers.dart';
import 'package:fiscora/features/expenses/services/pending_deletes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../core/sync/sync_test_fakes.dart';
import '../test_isar.dart';

const id = 'sms_acc_sbi_4124';

/// A removed account, restored on the server, on the phone that removed it.
void main() {
  late Directory dir;
  late FakeSyncApiClient api;
  final accounts = IsarAccountRepository();
  final expenses = IsarExpenseRepository();

  Expense paid(String txId, double amount) => Expense(
      id: txId, amount: amount, category: '', categoryId: 'food', merchant: 'Cafe $txId', accountId: id,
      date: DateTime.utc(2026, 12, 5), createdAt: DateTime.utc(2026, 12, 5));

  Future<void> removeAccount() async {
    for (final t in await expenses.getAllExpenseIds()) {
      await expenses.deleteExpense(t);
    }
    await accounts.deleteAccount(id);
  }

  setUp(() async {
    dir = await openTestIsar();
    api = FakeSyncApiClient();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(api);
    await accounts.addAccount(Account(
        id: id, name: 'SBI (xx4124)', institution: 'SBI', type: AccountType.bank_account, currentBalance: 1000,
        colorValue: 1, createdAt: DateTime.utc(2026)));
    await expenses.addExpense(paid('t1', 100));
    await expenses.addExpense(paid('t2', 50));
    await SyncEngine.instance.syncNow();
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  /// Back as it was, here and on the server, with nothing left to send.
  Future<void> expectRestored() async {
    final a = (await accounts.getAccounts()).single;
    expect((a.name, a.institution, a.currentBalance), ('SBI (xx4124)', 'SBI', 850));
    for (final t in ['t1', 't2']) {
      expect((expense(t)!.isDeleted, api.server.row('expense', t)!.deleted), (false, false), reason: t);
    }
    expect(outbox(), isEmpty);
  }

  test('it comes back with its transactions, and can be edited again', () async {
    await removeAccount();
    await SyncEngine.instance.syncNow();
    expect(await accounts.getAccounts(), isEmpty);
    // Nothing brings it back by itself.
    await SyncEngine.instance.syncNow();
    expect(await accounts.getAccounts(), isEmpty);

    api.server.restoreAccount(api.server.row('account', id)!.id);
    await SyncEngine.instance.syncNow();
    await expectRestored();
    expect(await accounts.isRemoved(id), isFalse);

    await expenses.updateExpense(paid('t1', 300));
    await SyncEngine.instance.syncNow();
    expect(api.server.payload('expense', 't1')['amount'], 300);
  });

  test('a copy from before the delete does not bring it back', () async {
    final old = await api.server.pull('account', null);
    await removeAccount();
    await SyncEngine.instance.syncNow();
    api.pages['account'] = [old];
    await SyncEngine.instance.syncNow();
    expect(await accounts.getAccounts(), isEmpty);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<ProviderContainer> open(WidgetTester tester, {Future<void> Function(BuildContext, ProviderContainer)? first}) async {
    late BuildContext page;
    await tester.pumpWidget(ProviderScope(
      overrides: [syncApiClientProvider.overrideWithValue(api)],
      child: MaterialApp(
          home: Scaffold(body: Builder(builder: (c) {
        page = c;
        return TextButton(
          onPressed: () =>
              showModalBottomSheet<void>(context: c, isScrollControlled: true, builder: (_) => const RemovedAccountsSheet()),
          child: const Text('open'),
        );
      }))),
    ));
    final c = ProviderScope.containerOf(page);
    await first?.call(page, c);
    await tester.tap(find.text('open'));
    await settle(tester);
    return c;
  }

  Future<void> restore(WidgetTester tester) async {
    await tester.tap(find.text('Restore'));
    await settle(tester);
    expect(api.restored, isEmpty, reason: 'it asks first');
    await tester.tap(find.text('Restore').last);
    await settle(tester);
  }

  testWidgets('from the sheet, right after removing it', (tester) async {
    await tester.runAsync(() async {
      await removeAccount(); // not synced yet: the sheet does that
      await open(tester);
      expect(find.text('SBI (xx4124)'), findsOneWidget);
      expect(find.textContaining('2 transactions, removed'), findsOneWidget);
      await restore(tester);
      expect(api.restored, hasLength(1));
      expect(find.byType(RemovedAccountsSheet), findsNothing);
      await expectRestored();
    });
  });

  testWidgets('with a delete still inside its Undo time', (tester) async {
    await tester.runAsync(() async {
      final c = await open(tester, first: (context, c) async {
        c.listen(visibleAccountsProvider, (_, _) {});
        c.read(pendingDeletesProvider.notifier).delete(ScaffoldMessenger.of(context), 't2');
        await expenses.deleteExpense('t1');
        await accounts.deleteAccount(id);
      });
      // The waiting delete went up before the list was asked for.
      expect(c.read(pendingDeletesProvider), isEmpty);
      expect(api.server.row('expense', 't2')!.deleted, isTrue);
      expect(find.textContaining('2 transactions, removed'), findsOneWidget);
      await restore(tester);
      // Past the 8 seconds nothing deletes it again.
      await tester.pump(const Duration(seconds: 12));
      await settle(tester);
      await SyncEngine.instance.syncNow();
      await expectRestored();
    });
  });

  testWidgets('after the Undo time a deleted row never shows again', (tester) async {
    await tester.runAsync(() async {
      final seen = <int>[];
      await open(tester, first: (context, c) async {
        c.listen(visibleExpensesProvider, (_, now) {
          if (now.hasValue) seen.add(now.value!.length);
        });
        await settle(tester);
        c.read(pendingDeletesProvider.notifier).delete(ScaffoldMessenger.of(context), 't2');
        await settle(tester);
        await c.read(pendingDeletesProvider.notifier).commit();
        await settle(tester);
        expect(c.read(pendingDeletesProvider), isEmpty);
      });
      expect(seen, [2, ...List.filled(seen.length - 1, 1)]);
    });
  });

  testWidgets('a delete the server has not taken stops it, with a way to try again', (tester) async {
    await tester.runAsync(() async {
      await removeAccount();
      api.onPush = (type, ops) async => throw httpError(503);
      await open(tester);
      expect(find.textContaining("Couldn't load removed accounts"), findsOneWidget);
      api.onPush = api.server.push;
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('SBI (xx4124)'), findsOneWidget);
    });
  });

  testWidgets('a failed restore says so in the sheet and keeps it open', (tester) async {
    await tester.runAsync(() async {
      await removeAccount();
      api.restoreError = offline();
      await open(tester);
      await restore(tester);
      expect(find.descendant(of: find.byType(RemovedAccountsSheet), matching: find.textContaining("Couldn't restore")),
          findsOneWidget);
      expect(find.text('Restore'), findsOneWidget);
    });
  });
}
