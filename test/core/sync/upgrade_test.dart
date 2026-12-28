import 'dart:convert';
import 'dart:io';

import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/sync/collections/account_collection.dart';
import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_metadata.dart';
import 'package:fiscora/core/sync/sync_state.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';

import '../../test_isar.dart';
import 'rule_server.dart';
import 'sync_test_fakes.dart';

/// Records and changes left on the phone by an earlier version of the app,
/// which did not keep some fields the account has. Against the rules of the
/// server deployed now, and of the next one, which leaves unsent fields alone.
void main() {
  late FakeSyncApiClient api;
  late RuleServer server;
  late Directory dir;
  final accounts = IsarAccountRepository();
  final expenses = IsarExpenseRepository();
  Future<bool> sync() => SyncEngine.instance.syncNow();

  AccountCollection card() => isar.accountCollections.where().clientIdEqualTo('card').findFirst()!;
  Map<String, dynamic> cardThere() => server.payload('account', 'card');

  /// The payload an earlier version queued: with the fields empty, or without
  /// them.
  void queueOld(String type, String id, Map<String, dynamic> payload, {required bool keys, String kind = 'update'}) =>
      isar.write((isar) => isar.outboxOperations.put(OutboxOperation(
            id: isar.outboxOperations.autoIncrement(),
            entityType: type,
            clientId: id,
            operationType: kind,
            payloadJson: jsonEncode({
              for (final e in payload.entries)
                if (keys || !const {'statementDay', 'dueDay', 'transferAccountId'}.contains(e.key)) e.key: e.value,
            }),
            createdAt: DateTime.utc(2026, 12, 20),
            attemptCount: 0,
            lastAttemptAt: DateTime.fromMillisecondsSinceEpoch(0).toUtc(),
            nextRetryAt: DateTime.utc(2026, 12, 20),
            outboxStatus: OutboxStatus.queued.name,
          )));

  /// The server has a card with billing days and a transfer to it. The phone
  /// has both, synced, from a version that did not keep those fields.
  Future<void> leftByOldApp() async {
    final created = DateTime.utc(2026);
    final account = Account(
        id: 'card', name: 'ICICI', type: AccountType.credit_card, currentBalance: 0, openingBalance: 0,
        creditLimit: 200000, colorValue: 1, createdAt: created);
    final transfer = Expense(
        id: 't', amount: 500, category: 'Transfers', categoryId: 'transfers', subcategoryId: 'transfers.self',
        merchant: 'Self', accountId: 'default_bank', date: DateTime.utc(2026, 12, 1), createdAt: DateTime.utc(2026, 12, 1));
    await server.push('account', [
      {
        'clientId': 'card', 'operationType': 'CREATE', 'clientVersion': 1,
        'payload': {
          ...AccountCollection.fromDomain(account).toSyncJson(),
          'statementDay': 18, 'dueDay': 5, 'accountNumberLast4': '4124',
        },
      },
    ]);
    await server.push('expense', [
      {
        'clientId': 't', 'operationType': 'CREATE', 'clientVersion': 1,
        'payload': {...ExpenseCollection.fromDomain(transfer).toSyncJson(), 'transferAccountId': 'card'},
      },
    ]);
    isar.write((isar) {
      isar.accountCollections.put(AccountCollection.fromDomain(account,
          serverId: server.row('account', 'card')!.id, syncStatus: SyncStatus.synced, dirty: false)
        ..id = isar.accountCollections.autoIncrement());
      isar.expenseCollections.put(ExpenseCollection.fromDomain(transfer,
          serverId: server.row('expense', 't')!.id, syncStatus: SyncStatus.synced, dirty: false)
        ..id = isar.expenseCollections.autoIncrement());
      // Its pulls were up to date: nothing would come again by itself.
      for (final type in ['account', 'expense']) {
        isar.syncStates.put(SyncState()
          ..id = isar.syncStates.autoIncrement()
          ..entityType = type
          ..lastPulledCursor = DateTime.utc(2100).toIso8601String()
          ..lastPulledAt = DateTime.utc(2026, 12, 20));
      }
    });
    server.log.clear();
  }

  /// From here on pulls bring what changed, as after a real pull.
  void pullFromStart() => isar.write((isar) {
        for (final s in isar.syncStates.where().findAll()) {
          if (s.lastPulledCursor != null) isar.syncStates.put(s..lastPulledCursor = null);
        }
      });

  setUp(() async {
    dir = await openTestIsar();
    api = FakeSyncApiClient();
    server = api.server;
    SyncEngine.instanceForTesting = SyncEngine.forTesting(api);
    await leftByOldApp();
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  for (final next in [false, true]) {
    group(next ? 'the next server:' : 'the server as deployed:', () {
      setUp(() => server.keepsUnsent = next);

      for (final keys in [true, false]) {
        test('changes queued before the upgrade, ${keys ? 'with the fields empty' : 'without the fields'}', () async {
          queueOld('account', 'card', {...card().toSyncJson(), 'name': 'ICICI Amazon'}, keys: keys);
          queueOld('expense', 't', {...expense('t')!.toSyncJson(), 'note': 'bill'}, keys: keys);
          isar.write((isar) {
            isar.accountCollections.put(card()..name = 'ICICI Amazon'..dirty = true);
            isar.expenseCollections.put(expense('t')!..note = 'bill'..dirty = true);
          });
          await sync();
          final c = cardThere();
          expect((c['name'], c['statementDay'], c['dueDay']), ('ICICI Amazon', 18, 5));
          final t = server.payload('expense', 't');
          expect((t['note'], t['transferAccountId']), ('bill', 'card'));
          expect(server.log, hasLength(2));
          for (final sent in server.log) {
            expect((sent.payload as Map).values, isNot(contains(null)));
          }
          // And the phone knows them now.
          expect((card().statementDay, card().dueDay, expense('t')!.transferAccountId), (18, 5, 'card'));
          expect(outbox(), isEmpty);
        });
      }

      test('a record edited after the upgrade, before any pull', () async {
        await accounts.updateAccountBalance('card', 2000);
        await expenses.updateExpense(expense('t')!.toDomain().copyWith(note: 'bill'));
        await sync();
        expect((cardThere()['statementDay'], cardThere()['dueDay']), (18, 5));
        expect(server.payload('expense', 't')['transferAccountId'], 'card');
        expect(expense('t')!.transferAccountId, 'card');
      });

      test('emptied by the user: sent as empty, also after more edits and before the first pull', () async {
        await sync();
        final a = card().toDomain();
        expect(a.dueDay, 5);
        Account without({int? statementDay, String name = 'ICICI'}) => Account(
            id: a.id, name: name, type: a.type, currentBalance: a.currentBalance, openingBalance: a.openingBalance,
            creditLimit: a.creditLimit, statementDay: statementDay, colorValue: a.colorValue, createdAt: a.createdAt);
        await accounts.updateAccount(without(statementDay: 18));
        await accounts.updateAccount(without(statementDay: 18, name: 'Renamed'));
        await sync();
        expect((cardThere()['name'], cardThere()['statementDay'], cardThere()['dueDay']), ('Renamed', 18, null));
        // It stays empty through later edits.
        await accounts.updateAccountBalance('card', 100);
        await sync();
        await sync();
        expect((cardThere()['dueDay'], card().dueDay), (null, null));

        // A transfer that no longer went to an account of the user.
        await expenses.updateExpense(expense('t')!.toDomain().copyWith(transferAccountId: ''));
        await sync();
        expect(server.payload('expense', 't')['transferAccountId'], '');
      });

      test('emptied after the upgrade while still offline: not filled in again', () async {
        isar.write((isar) => isar.accountCollections.put(card()..dueDay = 5));
        final a = card().toDomain();
        await accounts.updateAccount(Account(
            id: a.id, name: a.name, type: a.type, currentBalance: 0, openingBalance: 0, creditLimit: a.creditLimit,
            colorValue: a.colorValue, createdAt: a.createdAt));
        await sync();
        expect((cardThere()['statementDay'], cardThere()['dueDay']), (18, null));
        expect((card().statementDay, card().dueDay), (18, null));
      });

      test('a transfer turned into spending keeps no account', () async {
        await sync();
        await expenses.updateExpense(expense('t')!.toDomain()
            .copyWith(categoryId: 'food', subcategoryId: '', transferAccountId: ''));
        await sync();
        expect(server.payload('expense', 't')['transferAccountId'], '');
      });
    });
  }

  test('nothing is uploaded until the missing values were fetched; it is done once', () async {
    await accounts.updateAccountBalance('card', 2000);
    api.pullError = offline();
    expect(await sync(), isFalse);
    expect(server.log, isEmpty);
    expect(outbox(), hasLength(1));
    api.pullError = null;
    await sync();
    expect((cardThere()['dueDay'], cardThere()['openingBalance']), (5, 2000));
    api.pullCalls.clear();
    await accounts.updateAccountBalance('card', 3000);
    await sync();
    expect(api.pullCalls.take(2), isNot(['account', 'account']));
    expect(api.pullCalls.where((t) => t == 'expense').length, lessThanOrEqualTo(2));
  });

  test('the next server: a value set elsewhere meanwhile is kept, and reaches the phone', () async {
    server.keepsUnsent = true;
    server.editElsewhere('account', 'card', {'dueDay': null});
    pullFromStart();
    await sync();
    isar.write((isar) => isar.accountCollections.put(card()..dueDay = null));
    server.editElsewhere('account', 'card', {'dueDay': 9});
    // Saved without a change: with one, the user would be asked.
    await accounts.updateAccount(card().toDomain());
    await sync();
    await sync();
    expect((cardThere()['dueDay'], card().dueDay), (9, 9));
  });

  test('the last 4 digits: never sent; only the next server keeps them', () async {
    for (final next in [false, true]) {
      server.keepsUnsent = next;
      server.editElsewhere('account', 'card', {'accountNumberLast4': '4124'});
      pullFromStart();
      await sync();
      await accounts.updateAccountBalance('card', next ? 1 : 2);
      await sync();
      expect((server.log.last.payload as Map).containsKey('accountNumberLast4'), isFalse);
      expect(cardThere()['accountNumberLast4'], next ? '4124' : '', reason: 'next server: $next');
    }
  });
}
