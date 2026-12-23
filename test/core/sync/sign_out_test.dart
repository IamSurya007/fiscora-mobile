import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';
import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/sync_engine.dart';

import '../../test_isar.dart';
import 'sync_test_fakes.dart';

/// A pull that hangs until [release] is completed, like a slow network.
class _SlowClient extends FakeSyncApiClient {
  final release = Completer<void>();
  final started = Completer<void>();
  var slow = true;

  @override
  Future<Map<String, dynamic>> pull(String entityType, String? sinceCursor, {int limit = 200}) async {
    if (slow && entityType == 'expense') {
      if (!started.isCompleted) started.complete();
      await release.future;
    }
    return super.pull(entityType, sinceCursor, limit: limit);
  }
}

Map<String, dynamic> _expensePage(String id) => {
      'records': [
        {
          'id': 'srv-$id',
          'clientId': id,
          'version': 1,
          'updatedAt': '2026-12-01T10:00:00.000Z',
          'payload': {'amount': 100, 'category': 'Food', 'date': '2026-12-01T10:00:00.000Z', 'createdAt': '2026-12-01T10:00:00.000Z'},
        }
      ],
      'tombstones': [],
      'nextCursor': 'c1',
      'hasMore': false,
    };

void main() {
  late Directory dir;
  late _SlowClient api;
  late SyncEngine engine;

  setUp(() async {
    dir = await openTestIsar();
    api = _SlowClient();
    engine = SyncEngine.forTesting(api);
  });
  tearDown(() => closeTestIsar(dir));

  List<String> storedIds() =>
      IsarDatabase.instance.isar.expenseCollections.where().findAll().map((e) => e.clientId).toList();

  test('a sync in flight at sign-out neither delays it nor refills the wiped database', () async {
    api.pages['expense'] = [_expensePage('old-user')];
    final running = engine.syncNow();
    await api.started.future;

    // Sign-out: does not wait for the hanging request.
    unawaited(engine.suspend());
    await IsarDatabase.clearAll().timeout(const Duration(seconds: 2));

    // The next user signs in and syncs while the old request still hangs.
    engine.resume();
    api.slow = false;
    final next = engine.syncNow();
    api.release.complete();
    await Future.wait([running, next]);

    // Only one of the two cycles may have written: the page the old one got
    // was thrown away.
    expect(await running, isFalse);
    expect(await next, isTrue);
  });

  test('data the cancelled sync received is dropped', () async {
    api.pages['expense'] = [_expensePage('old-user')];
    final running = engine.syncNow();
    await api.started.future;
    unawaited(engine.suspend());
    await IsarDatabase.clearAll();
    api.release.complete();
    await running;
    expect(storedIds(), isEmpty);
  });

  test('nothing syncs while signed out', () async {
    await engine.suspend();
    expect(await engine.syncNow(), isFalse);
    expect(api.pullCalls, isEmpty);
  });
}
