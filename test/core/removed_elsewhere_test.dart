import 'dart:convert';
import 'dart:io';

import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/sync/collections/account_collection.dart';
import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_overview.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';

import '../support/app_harness.dart' show tx;
import '../test_isar.dart';
import 'sync/sync_test_fakes.dart';

/// An account removed on another device while a balance set here still waits.
void main() {
  late Directory dir;
  late FakeSyncApiClient api;
  final repo = IsarAccountRepository();

  void addTx(String id, double amount) => isar.write((isar) => isar.expenseCollections
      .put(ExpenseCollection.fromDomain(tx(id, amount, 'Shop', 'food', account: 'sbi'), serverId: 'srv-$id', dirty: false)
        ..id = isar.expenseCollections.autoIncrement()));

  setUp(() async {
    dir = await openTestIsar();
    api = FakeSyncApiClient()..onPush = (_, ops) async => [for (final o in ops) applied(o['clientId'] as String)];
    SyncEngine.instanceForTesting = SyncEngine.forTesting(api);
    await repo.addAccount(Account(
        id: 'sbi', name: 'SBI (xx4124)', institution: 'SBI', type: AccountType.bank_account, currentBalance: 0,
        colorValue: 1, createdAt: DateTime.utc(2026)));
    addTx('kept', 200);
    addTx('gone', 300);
    await SyncEngine.instance.syncNow();
    await repo.updateAccountBalance('sbi', 5000);
    api.onPush = (_, ops) async => [
          for (final o in ops) {...applied(o['clientId'] as String, version: 9, isDeleted: o['clientId'] == 'sbi')},
        ];
    await SyncEngine.instance.syncNow();
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  test('it needs the user, and the balance set here is kept until they choose', () async {
    expect((await SyncEngine.instance.watchOverview().first).state, SyncCardState.needsYou);
    final c = isar.conflictRecords.where().findAll().single;
    expect(jsonDecode(c.serverPayloadJson)['__serverDeleted'], isTrue);
    expect(jsonDecode(c.localPayloadJson)['currentBalance'], 5000);
    expect((await repo.getAccounts()).single.currentBalance, 5000);
  });

  test('Restore mine: a new account with that balance and the transactions still on it', () async {
    // The other device deleted one of its transactions with the account.
    isar.write((isar) {
      final t = isar.expenseCollections.where().clientIdEqualTo('gone').findFirst()!..isDeleted = true;
      isar.expenseCollections.put(t);
    });
    String? id;
    isar.write((_) => id = SyncEngine.instance.restoreDeletedAsNew('account', 'sbi'));
    final sent = <String>[];
    api.onPush = (type, ops) async {
      sent.addAll([for (final o in ops) '$type ${o['operationType']} ${o['clientId']}']);
      return [for (final o in ops) applied(o['clientId'] as String)];
    };
    await SyncEngine.instance.syncNow();

    final now = (await repo.getAccounts()).single;
    expect((now.id, now.name, now.currentBalance), (id, 'SBI (xx4124)', 5000));
    expect(isar.expenseCollections.where().clientIdEqualTo('kept').findFirst()!.accountId, id);
    expect(sent, ['account CREATE $id', 'expense UPDATE kept']);
    expect(await repo.isRemoved('sbi'), isTrue);
  });

  test('Accept delete: the account goes and nothing is pushed', () async {
    final c = isar.conflictRecords.where().findAll().single;
    isar.write((_) => SyncEngine.instance.applyConflictServerCopy('account', 'sbi', jsonDecode(c.serverPayloadJson)));
    expect(await repo.getAccounts(), isEmpty);
    expect(outbox(), isEmpty);
  });

  test('the shared Unassigned account is not copied', () {
    expect(SyncEngine.canRestoreAfterRemoteDelete('account', 'default_bank'), isFalse);
    expect(SyncEngine.canRestoreAfterRemoteDelete('account', 'sbi'), isTrue);
    expect(isar.accountCollections.where().count(), 1);
  });
}
