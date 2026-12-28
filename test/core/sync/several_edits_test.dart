import 'dart:convert';
import 'dart:io';

import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/repositories/isar_investment_repository.dart';
import 'package:fiscora/core/sync/collections/account_collection.dart';
import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/collections/investment_collection.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/services/expense_providers.dart';
import 'package:fiscora/features/investments/models/investment_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';

import '../../test_isar.dart';
import 'rule_server.dart';
import 'sync_test_fakes.dart';

/// The same record changed more than once around a sync, against the rules of
/// the server as deployed.
void main() {
  late FakeSyncApiClient api;
  late RuleServer server;
  late Directory dir;
  final expenses = IsarExpenseRepository();
  final accounts = IsarAccountRepository();

  setUp(() async {
    dir = await openTestIsar();
    api = FakeSyncApiClient();
    server = api.server;
    SyncEngine.instanceForTesting = SyncEngine.forTesting(api);
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  Expense exp(double amount) => Expense(
      id: 'e', amount: amount, category: '', categoryId: 'food', merchant: 'Swiggy',
      date: DateTime.utc(2026, 12, 1), createdAt: DateTime.utc(2026, 12, 1));
  Account acc(String name, {String id = 'a'}) => Account(
      id: id, name: name, type: AccountType.bank_account, institution: 'HDFC Bank', currentBalance: 100,
      colorValue: 1, createdAt: DateTime.utc(2026));

  AccountCollection account([String id = 'a']) => isar.accountCollections.where().clientIdEqualTo(id).findFirst()!;
  Future<bool> sync() => SyncEngine.instance.syncNow();
  int conflicts() => isar.conflictRecords.where().count();

  /// Phone and server agree, and nothing is left to send or to decide.
  void bothHave(double amount) {
    expect((expense('e')!.amount, server.payload('expense', 'e')['amount']), (amount, amount));
    expect((outbox().length, conflicts(), expense('e')!.dirty), (0, 0, false));
  }

  /// The server saves what it gets, but its answer never arrives.
  void loseNextAnswer({void Function()? then}) {
    api.onPush = (type, ops) async {
      api.onPush = server.push;
      await server.push(type, ops);
      then?.call();
      throw offline();
    };
  }

  group('before the first sync', () {
    test('added, then edited twice', () async {
      await expenses.addExpense(exp(100));
      await expenses.updateExpense(exp(200));
      await expenses.updateExpense(exp(300));
      expect(outbox().length, 1);
      await sync();
      bothHave(300);
    });

    for (final synced in [false, true]) {
      test('account name and balance changed one after the other, known to the server: $synced', () async {
        await accounts.addAccount(acc('HDFC'));
        if (synced) await sync();
        await accounts.updateAccount(acc('HDFC Salary'));
        await accounts.updateAccountBalance('a', 5000);
        await sync();
        final sent = server.payload('account', 'a');
        expect((sent['name'], sent['openingBalance'], sent['currentBalance']), ('HDFC Salary', 5000, 5000));
        expect((account().name, account().currentBalance, conflicts()), ('HDFC Salary', 5000, 0));
      });
    }

    test('added and deleted again: the server remembers the delete', () async {
      await expenses.addExpense(exp(100));
      await expenses.updateExpense(exp(200));
      await expenses.deleteExpense('e');
      await sync();
      expect((server.row('expense', 'e')!.deleted, expense('e')!.isDeleted, outbox().length), (true, true, 0));
    });
  });

  group('a record the server has', () {
    setUp(() async {
      await expenses.addExpense(exp(100));
      await sync();
    });

    test('category changed and undone before the sync is not a conflict', () async {
      final n = ExpenseNotifier(expenses);
      final before = (await expenses.getActiveExpense('e'))!;
      final move = await n.moveCategory(before, const CategorySelection('shopping', ''));
      await n.undoMove(move!);
      await sync();
      expect((conflicts(), server.payload('expense', 'e')['categoryId']), (0, 'food'));
    });

    test('three edits', () async {
      for (final v in [200.0, 300.0, 400.0]) {
        await expenses.updateExpense(exp(v));
      }
      expect(outbox().length, 1);
      await sync();
      bothHave(400);
    });

    test('edited, then deleted', () async {
      await expenses.updateExpense(exp(200));
      await expenses.deleteExpense('e');
      await sync();
      expect((server.row('expense', 'e')!.deleted, outbox().length, conflicts()), (true, 0, 0));
    });

    test('a real conflict still asks, with the last edit made here', () async {
      server.editElsewhere('expense', 'e', {'amount': 999});
      await expenses.updateExpense(exp(200));
      await expenses.updateExpense(exp(300));
      await sync();
      final c = isar.conflictRecords.where().findAll().single;
      expect((jsonDecode(c.localPayloadJson)['amount'], jsonDecode(c.serverPayloadJson)['amount']), (300, 999));
      expect((expense('e')!.amount, server.payload('expense', 'e')['amount'], outbox().length), (300, 999, 0));
    });

    test('refused, then corrected', () async {
      api.onPush = (type, ops) async => [
            for (final o in ops)
              if ((o['payload'] as Map)['amount'] == 200) {'clientId': o['clientId'], 'status': 'rejected'} else ...await server.push(type, [o]),
          ];
      await expenses.updateExpense(exp(200));
      await sync();
      expect(outbox().single.isStuck, isTrue);
      await expenses.updateExpense(exp(300));
      await sync();
      bothHave(300);
    });
  });

  group('edited while a sync is running', () {
    for (final known in [false, true]) {
      test('while its own earlier change is on its way, known to the server: $known', () async {
        await expenses.addExpense(exp(100));
        if (known) {
          await sync();
          await expenses.updateExpense(exp(200));
        }
        api.onPush = (type, ops) async {
          api.onPush = server.push;
          final answer = await server.push(type, ops);
          await expenses.updateExpense(exp(300));
          await expenses.updateExpense(exp(400));
          return answer;
        };
        await sync();
        bothHave(400);
      });
    }

    test('while an earlier batch is on its way', () async {
      for (var i = 0; i < 25; i++) {
        await accounts.addAccount(acc('A$i', id: 'a$i'));
      }
      api.onPush = (type, ops) async {
        api.onPush = server.push;
        await accounts.settleImported('a24',
            at: DateTime.now().add(const Duration(minutes: 1)), amount: 0, reportedBalance: 777);
        await accounts.updateAccountBalance('a23', 888);
        return server.push(type, ops);
      };
      await sync();
      for (final (id, value) in [('a24', 777.0), ('a23', 888.0)]) {
        expect((account(id).currentBalance, server.payload('account', id)['openingBalance']), (value, value));
      }
      expect(outbox(), isEmpty);
    });
  });

  group('the answer got lost', () {
    test('after adding, then edited', () async {
      await expenses.addExpense(exp(100));
      loseNextAnswer();
      await sync();
      await expenses.updateExpense(exp(200));
      await expenses.updateExpense(exp(300));
      await sync();
      bothHave(300);
    });

    test('after an edit, then edited again', () async {
      await expenses.addExpense(exp(100));
      await sync();
      await expenses.updateExpense(exp(200));
      loseNextAnswer();
      await sync();
      await expenses.updateExpense(exp(300));
      await sync();
      bothHave(300);
    });

    test('an investment sent twice is not a conflict with itself', () async {
      final repo = IsarInvestmentRepository();
      Investment inv(double v) => Investment(
          id: 'i', type: 'mf', name: 'Index fund', monthlyAmount: 0, principal: v, maturityAmount: 0,
          durationMonths: 12, startDate: DateTime(2026), maturityDate: DateTime(2027), institution: '');
      await repo.addInvestment(inv(100));
      await sync();
      await repo.updateInvestment(inv(200));
      loseNextAnswer();
      await sync();
      await sync();
      final row = isar.investmentCollections.where().clientIdEqualTo('i').findFirst()!;
      expect((conflicts(), outbox().length, row.dirty, server.payload('investment', 'i')['principal']), (0, 0, false, 200));
    });

    test('after adding, then edited here and on the web: the user decides', () async {
      await expenses.addExpense(exp(100));
      loseNextAnswer(then: () => server.editElsewhere('expense', 'e', {'amount': 999}));
      await sync();
      await expenses.updateExpense(exp(300));
      await sync();
      expect((conflicts(), expense('e')!.amount, server.payload('expense', 'e')['amount']), (1, 300, 999));
    });

    test('the app was closed before the answer, then edited', () async {
      await expenses.addExpense(exp(100));
      await sync();
      await expenses.updateExpense(exp(200));
      await server.push('expense', [
        {'clientId': 'e', 'operationType': 'UPDATE', 'clientVersion': 1, 'payload': jsonDecode(outbox().single.payloadJson)},
      ]);
      isar.write((isar) => isar.outboxOperations.put(outbox().single..outboxStatus = OutboxStatus.inFlight.name));
      await expenses.updateExpense(exp(300));
      await sync();
      bothHave(300);
    });
  });

  group('a queue left by an earlier version of the app', () {
    /// Earlier versions queued one operation for every edit.
    void queue(List<(String, double)> edits, {String? serverId, int version = 1}) => isar.write((isar) {
          final id = isar.expenseCollections.where().clientIdEqualTo('e').findFirst()?.id ??
              isar.expenseCollections.autoIncrement();
          for (final (op, amount) in edits) {
            final row = ExpenseCollection.fromDomain(exp(amount), serverId: serverId, version: version)..id = id;
            isar.expenseCollections.put(row);
            isar.outboxOperations.put(OutboxOperation(
              id: isar.outboxOperations.autoIncrement(),
              entityType: 'expense',
              clientId: 'e',
              operationType: op,
              payloadJson: jsonEncode(row.toSyncJson()),
              createdAt: DateTime.now().toUtc(),
              attemptCount: 0,
              lastAttemptAt: DateTime.fromMillisecondsSinceEpoch(0).toUtc(),
              nextRetryAt: DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
              outboxStatus: OutboxStatus.queued.name,
            ));
          }
        });

    test('added and edited', () async {
      queue([('create', 100), ('create', 200), ('create', 300)]);
      await sync();
      bothHave(300);
    });

    test('edited several times', () async {
      queue([('create', 100)]);
      await sync();
      queue([('update', 200), ('update', 300), ('update', 400)], serverId: expense('e')!.serverId);
      await sync();
      bothHave(400);
    });

    test('edited while the add was on its way', () async {
      queue([('create', 100)]);
      await sync();
      queue([('create', 200), ('update', 300)], serverId: expense('e')!.serverId);
      await sync();
      bothHave(300);
    });

    test('the server got the first ones, the phone never heard: asks rather than losing the edit', () async {
      queue([('create', 100), ('create', 200), ('create', 300)]);
      await server.push('expense', [
        for (final op in outbox().take(2))
          {'clientId': 'e', 'operationType': 'CREATE', 'clientVersion': 1, 'payload': jsonDecode(op.payloadJson)},
      ]);
      await sync();
      expect((conflicts(), expense('e')!.amount), (1, 300));
    });
  });

  group('what the server does not know or the phone does not know', () {
    test('Bank or provider stays after changes from the server', () async {
      await accounts.addAccount(acc('HDFC'));
      await sync();
      server.editElsewhere('account', 'a', {'name': 'HDFC Joint'});
      await sync();
      expect((account().name, account().institution), ('HDFC Joint', 'HDFC Bank'));
      await accounts.updateAccount(acc('Mine'));
      server.editElsewhere('account', 'a', {'name': 'Theirs'});
      await sync();
      final c = isar.conflictRecords.where().findAll().single;
      isar.write((_) => SyncEngine.instance.applyConflictServerCopy('account', 'a', jsonDecode(c.serverPayloadJson)));
      expect((account().name, account().institution), ('Theirs', 'HDFC Bank'));
    });

    test('the last 4 digits set on the web are never sent back as a blank', () async {
      await accounts.addAccount(acc('HDFC'));
      await sync();
      server.editElsewhere('account', 'a', {'accountNumberLast4': '4132'});
      await sync();
      await accounts.updateAccount(acc('HDFC Salary'));
      await sync();
      expect(server.log.where((o) => o.type == 'account').expand((o) => o.payload.keys),
          isNot(anyElement(contains('Last4'))));
    });
  });
}
