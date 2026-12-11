import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';

import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_metadata.dart';
import 'package:fiscora/core/sync/sync_state.dart';

import '../../test_isar.dart';
import 'sync_test_fakes.dart';

void main() {
  late Directory dir;
  late FakeSyncApiClient api;
  late SyncEngine engine;

  setUp(() async {
    dir = await openTestIsar();
    api = FakeSyncApiClient();
    engine = SyncEngine.forTesting(api);
    SyncEngine.instanceForTesting = engine;
  });

  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  group('push', () {
    test('applied: the op is removed and the record is synced with the server identity', () async {
      seedExpense('e1');
      api.onPush = (type, ops) async => [applied('e1', version: 3)];

      expect(await engine.pushPendingOutbox(), 1);

      final row = expense('e1')!;
      expect(outbox(), isEmpty);
      expect(row.dirty, isFalse);
      expect(row.syncStatus, SyncStatus.synced.name);
      expect(row.serverId, 'srv-e1');
      expect(row.version, 3);
    });

    test('conflict: the record is flagged and a conflict record keeps the server identity', () async {
      seedExpense('e1', op: 'update', serverId: 'srv-e1');
      api.onPush = (type, ops) async => [
            {
              'clientId': 'e1',
              'status': 'conflict',
              'serverId': 'srv-e1',
              'serverVersion': 5,
              'serverUpdatedAt': '2026-12-01T10:00:00.000Z',
              'remotePayload': {'amount': 999},
            }
          ];

      await engine.pushPendingOutbox();

      expect(outbox(), isEmpty);
      expect(expense('e1')!.syncStatus, SyncStatus.conflict.name);
      final conflict = isar.conflictRecords.where().clientIdEqualTo('e1').findFirst()!;
      final server = jsonDecode(conflict.serverPayloadJson) as Map<String, dynamic>;
      expect(server['amount'], 999);
      expect(server['__serverVersion'], 5);
    });

    test('rejected result: the op is kept as rejected with the reason and the record is flagged', () async {
      seedExpense('e1');
      api.onPush = (type, ops) async => [
            {'clientId': 'e1', 'status': 'rejected', 'reason': 'Account not found'}
          ];

      await engine.pushPendingOutbox();

      final op = outbox().single;
      expect(op.outboxStatus, OutboxStatus.rejected.name);
      expect(op.lastError, 'Account not found');
      expect(expense('e1')!.syncStatus, SyncStatus.failed.name);

      // Not retried automatically.
      api.pushCalls.clear();
      await engine.pushPendingOutbox();
      expect(api.pushCalls, isEmpty);
    });

    test('a 4xx answer splits the batch to reject only the bad op', () async {
      seedExpense('good1');
      seedExpense('bad');
      seedExpense('good2');
      api.onPush = (type, ops) async {
        if (ops.any((o) => o['clientId'] == 'bad')) throw httpError(400);
        return [for (final o in ops) applied(o['clientId'] as String)];
      };

      await engine.pushPendingOutbox();

      final left = outbox();
      expect(left.map((o) => o.clientId), ['bad']);
      expect(left.single.outboxStatus, OutboxStatus.rejected.name);
      expect(left.single.lastError, contains('HTTP 400'));
      expect(expense('good1')!.syncStatus, SyncStatus.synced.name);
      expect(expense('good2')!.syncStatus, SyncStatus.synced.name);
      expect(expense('bad')!.syncStatus, SyncStatus.failed.name);
    });

    test('a network error mid-push backs off without giving up and stops the other entity pushes', () async {
      seedExpense('e1');
      seedExpense('e2');
      seedLoan('l1');
      api.onPush = (type, ops) async => throw offline();

      await engine.pushPendingOutbox();

      expect(api.pushCalls, hasLength(1), reason: 'the second entity type must not wait out another timeout');
      final ops = outbox();
      final pushed = ops.where((o) => api.pushCalls.single.startsWith(o.entityType)).toList();
      final skipped = ops.where((o) => !api.pushCalls.single.startsWith(o.entityType)).toList();
      expect(pushed.every((o) => o.outboxStatus == OutboxStatus.failed.name && o.attemptCount == 1), isTrue);
      expect(skipped.every((o) => o.outboxStatus == OutboxStatus.queued.name && o.attemptCount == 0), isTrue);
    });

    test('a network error never kills an op, however many attempts it has had', () async {
      seedExpense('e1');
      isar.write((isar) {
        final op = isar.outboxOperations.where().findFirst()!..attemptCount = 50;
        isar.outboxOperations.put(op);
      });
      api.onPush = (type, ops) async => throw offline();

      await engine.pushPendingOutbox();

      expect(outbox().single.outboxStatus, OutboxStatus.failed.name);
    });

    test('server errors past the cap mark the op dead and the record not synced', () async {
      seedExpense('e1');
      isar.write((isar) {
        final op = isar.outboxOperations.where().findFirst()!..attemptCount = OutboxOperation.maxAttempts - 1;
        isar.outboxOperations.put(op);
      });
      api.onPush = (type, ops) async => throw httpError(503);

      await engine.pushPendingOutbox();

      final op = outbox().single;
      expect(op.outboxStatus, OutboxStatus.dead.name);
      expect(op.lastError, contains('HTTP 503'));
      expect(expense('e1')!.syncStatus, SyncStatus.failed.name);
    });

    test('a sync cycle that finds the server unreachable does not pull', () async {
      seedExpense('e1');
      api.onPush = (type, ops) async => throw offline();

      final ok = await engine.runSyncCycle(forcePull: true);

      expect(ok, isFalse);
      expect(api.pullCalls, isEmpty);
    });

    test('retry re-queues a rejected op with the current record; discard drops a never-synced record', () async {
      seedExpense('e1', amount: 100);
      api.onPush = (type, ops) async => [
            {'clientId': 'e1', 'status': 'rejected'}
          ];
      await engine.pushPendingOutbox();
      final rejected = outbox().single;
      expect(rejected.lastError, 'Rejected by the server');

      // The user fixes the amount, then retries.
      isar.write((isar) => isar.expenseCollections.put(expense('e1')!..amount = 250));
      await engine.retryStuckOperation(rejected.id);
      final retried = outbox().single;
      expect(retried.outboxStatus, OutboxStatus.queued.name);
      expect(retried.lastError, isNull);
      expect(jsonDecode(retried.payloadJson)['amount'], 250);

      // Rejected again, then discarded: the record never reached the server.
      await engine.pushPendingOutbox();
      await engine.discardStuckOperation(outbox().single.id);
      expect(outbox(), isEmpty);
      expect(expense('e1')!.isDeleted, isTrue);
    });
  });

  group('pull', () {
    Map<String, dynamic> record(String clientId, {Object? amount = 120, Object updatedAt = '2026-12-01T10:00:00.000Z'}) => {
          'id': 'srv-$clientId',
          'clientId': clientId,
          'version': 2,
          'updatedAt': updatedAt,
          'payload': {
            'amount': amount,
            'category': 'Food',
            'date': '2026-12-01T00:00:00.000Z',
            'createdAt': '2026-12-01T00:00:00.000Z',
          },
        };

    test('a bad record is skipped, the rest of the page applies and the cursor moves on', () async {
      api.pages['expense'] = [
        {
          'records': [
            record('good1'),
            record('bad-date', updatedAt: 'not-a-date'),
            record('bad-amount', amount: 'abc'),
            'not even a map',
            record('good2'),
          ],
          'tombstones': [],
          'nextCursor': 'cursor-1',
          'hasMore': false,
        }
      ];

      await engine.pullEntity('expense', force: true);

      expect(expense('good1')!.amount, 120);
      expect(expense('good2')!.amount, 120);
      expect(expense('bad-date'), isNull);
      expect(expense('bad-amount'), isNull);
      final state = isar.syncStates.where().entityTypeEqualTo('expense').findFirst()!;
      expect(state.lastPulledCursor, 'cursor-1');
    });

    test('a remote delete of a record with unsynced edits raises a conflict instead of deleting it', () async {
      seedExpense('e1', op: 'update', serverId: 'srv-e1', amount: 300);
      api.pages['expense'] = [
        {
          'records': [],
          'tombstones': ['e1'],
          'nextCursor': 'cursor-1',
          'hasMore': false,
        }
      ];

      await engine.pullEntity('expense', force: true);

      final row = expense('e1')!;
      expect(row.isDeleted, isFalse);
      expect(row.dirty, isTrue);
      expect(row.amount, 300);
      expect(row.syncStatus, SyncStatus.conflict.name);
      final conflict = isar.conflictRecords.where().clientIdEqualTo('e1').findFirst()!;
      expect(jsonDecode(conflict.serverPayloadJson)['__serverDeleted'], isTrue);
      expect(outbox(), isEmpty, reason: 'the queued edit waits for the user');
    });

    test('a deleted record in the records list is also a conflict when the local copy is dirty', () async {
      seedExpense('e1', op: 'update', serverId: 'srv-e1');
      api.pages['expense'] = [
        {
          'records': [record('e1')..['isDeleted'] = true],
          'tombstones': [],
          'nextCursor': 'cursor-1',
          'hasMore': false,
        }
      ];

      await engine.pullEntity('expense', force: true);

      expect(expense('e1')!.isDeleted, isFalse);
      expect(expense('e1')!.syncStatus, SyncStatus.conflict.name);
    });

    test('a remote delete of a clean record deletes it', () async {
      seedExpense('e1', op: 'update', serverId: 'srv-e1');
      isar.write((isar) {
        isar.expenseCollections.put(expense('e1')!..dirty = false);
        isar.outboxOperations.clear();
      });
      api.pages['expense'] = [
        {'records': [], 'tombstones': ['e1'], 'nextCursor': 'c', 'hasMore': false}
      ];

      await engine.pullEntity('expense', force: true);

      expect(expense('e1')!.isDeleted, isTrue);
    });

    test('an edit pushed onto a record deleted elsewhere becomes a conflict; restoring pushes a copy', () async {
      seedExpense('e1', op: 'update', serverId: 'srv-e1', amount: 300);
      api.onPush = (type, ops) async => [applied('e1', version: 4, isDeleted: true)];

      await engine.pushPendingOutbox();

      expect(expense('e1')!.isDeleted, isFalse);
      expect(expense('e1')!.syncStatus, SyncStatus.conflict.name);

      String? newId;
      isar.write((_) => newId = engine.restoreDeletedAsNew('expense', 'e1'));
      expect(newId, isNotNull);
      expect(expense('e1')!.isDeleted, isTrue);
      expect(expense(newId!)!.amount, 300);
      expect(outbox().single.clientId, newId);
      expect(outbox().single.operationType, 'create');
    });
  });

  group('helpers', () {
    test('retry delay doubles from 2s and caps at 5 minutes', () {
      expect(SyncEngine.retryDelay(0), const Duration(seconds: 2));
      expect(SyncEngine.retryDelay(1), const Duration(seconds: 4));
      expect(SyncEngine.retryDelay(3), const Duration(seconds: 16));
      expect(SyncEngine.retryDelay(8), const Duration(seconds: 300));
      expect(SyncEngine.retryDelay(200), const Duration(seconds: 300));
    });

    test('push errors are classified', () {
      expect(classifyPushError(offline()), PushErrorKind.network);
      expect(classifyPushError(DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.receiveTimeout,
      )), PushErrorKind.network);
      expect(classifyPushError(httpError(400)), PushErrorKind.rejected);
      expect(classifyPushError(httpError(422)), PushErrorKind.rejected);
      expect(classifyPushError(httpError(408)), PushErrorKind.server);
      expect(classifyPushError(httpError(429)), PushErrorKind.server);
      expect(classifyPushError(httpError(500)), PushErrorKind.server);
      expect(classifyPushError(httpError(401)), PushErrorKind.auth);
      expect(classifyPushError(StateError('x')), PushErrorKind.server);
    });
  });
}
