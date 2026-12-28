import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';
import 'package:fiscora/core/sync/collections/account_collection.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_overview.dart';
import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';

import '../../test_isar.dart';
import 'sync_test_fakes.dart';

void main() {
  late FakeSyncApiClient api;
  late Directory dir;
  setUp(() async {
    dir = await openTestIsar();
    api = FakeSyncApiClient();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(api);
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  test('a balance is sent before a long queue of transactions, which goes in small batches', () async {
    for (var i = 0; i < 45; i++) {
      seedExpense('e$i');
    }
    await IsarAccountRepository().addAccount(Account(
        id: 'hdfc', name: 'HDFC', type: AccountType.bank_account, currentBalance: 0,
        colorValue: 1, createdAt: DateTime.utc(2026)));
    await IsarAccountRepository().updateAccountBalance('hdfc', 5000);

    final sent = <String, int>{};
    api.onPush = (type, ops) async {
      // What the live server did with a big batch: nothing before the timeout.
      if (ops.length > SyncEngine.pushBatchSize) throw offline();
      for (final o in ops) {
        sent['$type:${o['clientId']}'] = 1;
      }
      return [for (final o in ops) applied(o['clientId'] as String)];
    };
    await SyncEngine.instance.syncNow();

    expect(api.pushCalls.first, startsWith('account:hdfc'));
    expect(sent.length, 46);
    expect(outbox(), isEmpty);
    expect(isar.accountCollections.where().clientIdEqualTo('hdfc').findFirst()!.currentBalance, 5000);
  });

  test('batches that got through stay saved when the connection drops', () async {
    for (var i = 0; i < 45; i++) {
      seedExpense('e$i');
    }
    var calls = 0;
    api.onPush = (type, ops) async {
      if (++calls > 1) throw offline();
      return [for (final o in ops) applied(o['clientId'] as String)];
    };
    await SyncEngine.instance.syncNow();
    expect(calls, 2);
    expect(outbox().length, 25);
  });

  test('the status card counts down during a long upload and never says all is saved', () async {
    for (var i = 0; i < 45; i++) {
      seedExpense('e$i');
    }
    final seen = <SyncOverview>[];
    final sub = SyncEngine.instance.watchOverview().listen(seen.add);
    final during = <(SyncCardState, int)>[];
    var done = false;
    api.onPush = (type, ops) async {
      if (done) return [for (final o in ops) applied(o['clientId'] as String)];
      await Future<void>.delayed(const Duration(milliseconds: 50));
      during.add((seen.last.state, seen.last.waiting));
      return [for (final o in ops) applied(o['clientId'] as String)];
    };
    await SyncEngine.instance.syncNow();
    done = true;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();

    expect(during, [(SyncCardState.syncing, 45), (SyncCardState.syncing, 25), (SyncCardState.syncing, 5)]);
    expect(seen.where((s) => s.waiting > 0).map((s) => s.state), isNot(contains(SyncCardState.fine)));
    expect((seen.last.state, seen.last.waiting), (SyncCardState.fine, 0));
  });

  test('after a timeout the card says so, and Try again sends the change at once', () async {
    seedExpense('e1');
    api.onPush = (type, ops) async => throw offline();
    await SyncEngine.instance.syncNow();
    var card = await SyncEngine.instance.watchOverview().first;
    expect((card.state, card.waiting), (SyncCardState.failed, 1));

    api.onPush = (type, ops) async => [for (final o in ops) applied(o['clientId'] as String)];
    await SyncEngine.instance.syncNow();
    card = await SyncEngine.instance.watchOverview().first;
    expect(outbox(), isEmpty);
    expect((card.state, card.waiting), (SyncCardState.fine, 0));
  });
}
