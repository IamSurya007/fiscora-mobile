import 'dart:convert';
import 'dart:io';

import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_overview.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/auth/presentation/screens/conflict_resolution_screen.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';

import '../../test_isar.dart';
import 'sync_test_fakes.dart';

/// Working without a connection, closing the app, an ended session, and the
/// same record changed on another device. The phone's own database and sync,
/// against the rules of the server.
void main() {
  late Directory dir;
  late FakeSyncApiClient api;
  final expenses = IsarExpenseRepository();

  Expense paid(String id, double amount) => Expense(
      id: id, amount: amount, category: '', categoryId: 'food', merchant: 'Cafe $id',
      date: DateTime.utc(2026, 12, 5), createdAt: DateTime.utc(2026, 12, 5));

  void start() => SyncEngine.instanceForTesting = SyncEngine.forTesting(api);

  /// The app is closed and opened: a new database handle and a new engine.
  Future<void> restart() async {
    SyncEngine.instanceForTesting = null;
    await IsarDatabase.close();
    await IsarDatabase.init(directory: dir.path, name: 'test');
    start();
  }

  void connection({required bool on}) {
    api
      ..onPush = on ? api.server.push : ((_, _) async => throw offline())
      ..pullError = on ? null : offline();
  }

  Future<bool> sync() => SyncEngine.instance.syncNow();
  Future<List<String>> visible() async => [for (final e in await expenses.watchExpenses().first) '${e.id} ${e.amount}']..sort();
  Future<SyncOverview> card() => SyncEngine.instance.watchOverview().first;

  setUp(() async {
    dir = await openTestIsar();
    api = FakeSyncApiClient();
    start();
    await expenses.addExpense(paid('a', 10));
    await expenses.addExpense(paid('b', 20));
    await sync();
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  test('MOB-13, FORM-10: added, edited and deleted offline, closed, then online: each arrives once', () async {
    connection(on: false);
    await expenses.addExpense(paid('c', 30));
    await expenses.updateExpense(paid('a', 11));
    await expenses.deleteExpense('b');
    expect(await visible(), ['a 11.0', 'c 30.0'], reason: 'at once');
    await sync();
    expect((await card()).waiting, 3);

    await restart();
    expect(await visible(), ['a 11.0', 'c 30.0'], reason: 'after opening again');
    expect((await card()).waiting, 3);

    connection(on: true);
    api.server.log.clear();
    await sync();
    await sync();
    expect([for (final o in api.server.log) '${o.op} ${o.id}']..sort(), ['CREATE c', 'DELETE b', 'UPDATE a']);
    expect(api.server.tables['expense'], hasLength(3));
    expect((api.server.payload('expense', 'a')['amount'], api.server.row('expense', 'b')!.deleted), (11, true));
    expect(await visible(), ['a 11.0', 'c 30.0']);
    expect(outbox(), isEmpty);
  });

  test('MOB-14: closed right after a delete: fully there or fully gone', () async {
    // Closed inside the Undo time: nothing was written yet, so it is back.
    await restart();
    expect(await visible(), ['a 10.0', 'b 20.0']);
    // Closed just after it: gone, and the server hears of it later.
    await expenses.deleteExpense('b');
    await restart();
    expect(await visible(), ['a 10.0']);
    await sync();
    expect(api.server.row('expense', 'b')!.deleted, isTrue);
  });

  test('MOB-26: the session ends with changes waiting: kept, and sent after signing in', () async {
    api
      ..onPush = ((_, _) async => throw httpError(401))
      ..pullError = httpError(401);
    await expenses.updateExpense(paid('a', 12));
    for (var i = 0; i < 8; i++) {
      await sync();
    }
    expect(outbox().single.outboxStatus, isNot(OutboxStatus.dead.name));
    expect((await card()).waiting, 1);
    await restart();
    connection(on: true);
    await sync();
    expect(api.server.payload('expense', 'a')['amount'], 12);
    expect(outbox(), isEmpty);
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> openScreen(WidgetTester t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 1200);
    addTearDown(t.view.reset);
    await t.pumpWidget(const ProviderScope(child: MaterialApp(home: ConflictResolutionScreen())));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await settle(t);
  }

  for (final (choice, amount) in [('Keep this phone', 15), ('Keep account', 99)]) {
    testWidgets('MOB-24: edited on two devices, $choice: both end with it', (t) async {
      await t.runAsync(() async {
        api.server.editElsewhere('expense', 'a', {'amount': 99});
        await expenses.updateExpense(paid('a', 15));
        await sync();
        expect((await card()).needsYou, 1);

        await openScreen(t);
        await tap(t, 'Transaction changed in two places');
        expect((find.text('This phone').evaluate().length, find.text('Your account').evaluate().length), (1, 1));
        expect((find.text('Amount').evaluate().length, find.text('Merchant').evaluate().length), (1, 0),
            reason: 'only what differs');
        await tap(t, choice);
        await sync();
        await sync();
        expect((expense('a')!.amount, api.server.payload('expense', 'a')['amount']), (amount, amount));
        expect((isar.conflictRecords.where().count(), outbox().length), (0, 0));
        expect((await card()).state, SyncCardState.fine);
      });
    });
  }

  for (final (choice, live) in [('Restore mine', 1), ('Accept delete', 0)]) {
    testWidgets('MOB-24: deleted elsewhere, edited here, $choice', (t) async {
      await t.runAsync(() async {
        api.server.deleteElsewhere('expense', 'a');
        await expenses.updateExpense(paid('a', 15));
        await sync();
        await openScreen(t);
        await tap(t, 'Transaction changed in two places');
        await tap(t, choice);
        await sync();
        final there = api.server.tables['expense']!.where((r) => !r.deleted && r.clientId != 'b').toList();
        expect(there, hasLength(live));
        expect((await visible()).where((v) => !v.startsWith('b')), hasLength(live));
        if (live == 1) expect(there.single.fields['amount'], 15);
        expect(outbox(), isEmpty);
      });
    });
  }

  testWidgets('MOB-24: deleted here, edited elsewhere: the delete wins on both', (t) async {
    await t.runAsync(() async {
      api.server.editElsewhere('expense', 'a', {'amount': 99});
      await expenses.deleteExpense('a');
      await sync();
      await sync();
      expect(await visible(), ['b 20.0']);
      expect(api.server.row('expense', 'a')!.deleted, isTrue);
      expect(isar.conflictRecords.where().count(), 0);
    });
  });

  testWidgets('MOB-25: a refused change: Retry after the cause is gone, Discard, and the count', (t) async {
    await t.runAsync(() async {
      // The server refuses a payment on an account it has never seen.
      await expenses.addExpense(paid('x', 5).copyWith(accountId: 'later'));
      await expenses.addExpense(paid('y', 6).copyWith(accountId: 'never'));
      await sync();
      expect((await card()).needsYou, 2);
      await openScreen(t);
      expect(find.text('Transaction not synced'), findsNWidgets(2));
      expect(find.text('Rejected by the server'), findsNWidgets(2));

      await IsarAccountRepository().addAccount(Account(
          id: 'later', name: 'Axis', type: AccountType.bank_account, currentBalance: 0, colorValue: 1,
          createdAt: DateTime.utc(2026)));
      await sync();
      final x = outbox().indexWhere((o) => jsonDecode(o.payloadJson)['accountId'] == 'later');
      await t.tap(find.text('Retry').at(x));
      await settle(t);
      await sync();
      expect(api.server.row('expense', 'x'), isNotNull);
      expect((await card()).needsYou, 1);
      await settle(t);

      await tap(t, 'Discard');
      expect(find.text('Discard this change?'), findsOneWidget);
      await t.tap(find.text('Discard').last);
      await settle(t);
      expect((await card()).needsYou, 0);
      expect((await visible()).any((v) => v.startsWith('y')), isFalse);
      expect(find.text('Everything is synced'), findsOneWidget);
    });
  });
}
