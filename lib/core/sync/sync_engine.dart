import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:isar_plus/isar_plus.dart';
import 'package:uuid/uuid.dart';

import '../../features/expenses/models/expense_model.dart';
import '../../features/investments/models/investment_model.dart';
import '../../features/loans/models/loan_model.dart';
import '../../features/accounts/models/account_model.dart';
import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/collections/loan_collection.dart';
import 'package:fiscora/core/sync/collections/investment_collection.dart';
import 'package:fiscora/core/sync/collections/budget_collection.dart';
import 'package:fiscora/core/sync/collections/category_rule_collection.dart';
import 'package:fiscora/core/sync/collections/category_collection.dart';
import 'package:fiscora/core/sync/collections/account_collection.dart';
import 'package:fiscora/core/sync/conflict_resolver.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_api_client.dart';
import 'package:fiscora/core/sync/sync_metadata.dart';
import 'package:fiscora/core/sync/sync_overview.dart';
import 'package:fiscora/core/sync/sync_state.dart';
import 'package:fiscora/core/utils/dates.dart';
import '../services/account_balances.dart';

/// How a failed push should be handled.
enum PushErrorKind {
  /// No answer from the server (offline, timeout, DNS): back off, never give up.
  network,
  /// The server failed (5xx, 408, 429): back off, give up after the cap.
  server,
  /// 401/403: the session needs refreshing, the record is not at fault. Back
  /// off, never give up.
  auth,
  /// The server refused the request (4xx): the operation won't succeed as is.
  rejected,
}

@visibleForTesting
PushErrorKind classifyPushError(Object e) {
  if (e is! DioException) return PushErrorKind.server;
  final code = e.response?.statusCode;
  if (code == null) {
    return e.type == DioExceptionType.badResponse ? PushErrorKind.server : PushErrorKind.network;
  }
  if (code == 401 || code == 403) return PushErrorKind.auth;
  if (code == 408 || code == 429) return PushErrorKind.server;
  if (code >= 400 && code < 500) return PushErrorKind.rejected;
  return PushErrorKind.server;
}

/// The user signed out while a cycle was running.
class _SyncCancelled implements Exception {
  const _SyncCancelled();
}

class _PushOutcome {
  final int processed;
  final bool networkError;
  const _PushOutcome(this.processed, {this.networkError = false});
}

class SyncEngine {
  static SyncEngine? _instance;
  final SyncApiClient _apiClient;
  bool _isSyncing = false;
  Timer? _debounceTimer;

  SyncEngine._(this._apiClient);

  /// An engine that doesn't listen to connectivity, for tests.
  @visibleForTesting
  SyncEngine.forTesting(this._apiClient);

  /// Makes [instance] return [engine] (null resets it), for tests.
  @visibleForTesting
  static set instanceForTesting(SyncEngine? engine) {
    // A sync the old one still had planned must not run in the next test.
    if (!identical(engine, _instance)) _instance?.suspend();
    _instance = engine;
  }

  static SyncEngine get instance {
    if (_instance == null) {
      throw StateError('SyncEngine has not been initialized. Call init() first.');
    }
    return _instance!;
  }

  static void init(SyncApiClient apiClient) {
    if (_instance != null) return;
    _instance = SyncEngine._(apiClient);
    _instance!._startListeningToConnectivity();
  }

  bool _wasOffline = false;

  /// Whether the last cycle ran to its end.
  bool _lastSyncFailed = false;

  /// Fires when [_isSyncing], [_wasOffline] or [_lastSyncFailed] changes.
  final _statusChanged = StreamController<void>.broadcast();

  void _startListeningToConnectivity() {
    Connectivity().onConnectivityChanged.listen((results) {
      // connectivity_plus v6 onConnectivityChanged returns a List<ConnectivityResult>
      // Check if there is any active non-none connection
      final hasConnection = results.any((result) => result != ConnectivityResult.none);
      if (hasConnection && _wasOffline) {
        _wasOffline = false;
        _statusChanged.add(null);
        triggerSync(immediate: false);
      } else if (!hasConnection && !_wasOffline) {
        _wasOffline = true;
        _statusChanged.add(null);
      }
    });
  }

  void triggerSync({bool immediate = false}) {
    if (immediate) {
      _debounceTimer?.cancel();
      _executeSync();
      return;
    }

    // Debounce triggers by 3 seconds to batch rapid local database mutations (e.g. bulk SMS imports)
    // and minimize redundant serverless invocations.
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(seconds: 3), () {
      _executeSync();
    });
  }

  Completer<bool>? _currentSync;

  // A change saved while a cycle was finishing must not wait for the next edit.
  bool _runAgain = false;

  Future<void> _executeSync() async {
    if (_isSyncing) {
      _runAgain = true;
      return;
    }
    await _runExclusive(forcePull: false);
  }

  /// Runs one push + full pull and completes when local data is up to date
  /// with the server. Callers that must not act on stale local data (e.g. the
  /// SMS scan after a reinstall) await this. Returns false if the server
  /// could not be reached.
  Future<bool> syncNow() async {
    _debounceTimer?.cancel();
    // Let an in-flight cycle finish, then run a forced one so nothing is throttled.
    if (_currentSync != null) {
      await _currentSync!.future;
    }
    // Someone asked for it: changes waiting out a pause after a failure go now.
    if (!_suspended) _endRetryPauses();
    return _runExclusive(forcePull: true);
  }

  void _endRetryPauses() {
    final now = DateTime.now().toUtc();
    IsarDatabase.instance.isar.write((isar) {
      final paused = isar.outboxOperations
          .where()
          .outboxStatusEqualTo(OutboxStatus.failed.name)
          .and()
          .nextRetryAtGreaterThan(now)
          .findAll();
      for (final op in paused) {
        isar.outboxOperations.put(op..nextRetryAt = now.subtract(const Duration(seconds: 1)));
      }
    });
  }

  /// Records with something only this phone has: changes the server has not
  /// accepted, and conflicts the user has not decided.
  Future<int> pendingOutboxCount() async {
    final isar = IsarDatabase.instance.isar;
    return {
      for (final o in isar.outboxOperations.where().findAll()) '${o.entityType}:${o.clientId}',
      for (final c in isar.conflictRecords.where().findAll()) '${c.entityType}:${c.clientId}',
    }.length;
  }

  /// Whether a delete made here has not reached the server.
  bool get hasWaitingDeletes => IsarDatabase.instance.isar.outboxOperations
      .where()
      .findAll()
      .any((o) => o.operationType == 'delete');

  /// Changes the server refused or that failed too often: shown on the sync
  /// screen, with the reason, until the user retries or discards them.
  Stream<List<OutboxOperation>> watchStuckOperations() {
    return IsarDatabase.instance.isar.outboxOperations
        .where()
        .sortByCreatedAt()
        .watch(fireImmediately: true)
        // Not part of the query: that is not told when a change stops being
        // stuck, so a retried one would stay on the screen.
        .map((ops) => [for (final o in ops) if (o.isStuck) o]);
  }

  /// Number of records needing the user: not-synced changes plus conflicts.
  Stream<int> watchSyncIssueCount() {
    final isar = IsarDatabase.instance.isar;
    final controller = StreamController<int>();
    var stuck = 0;
    var conflicts = 0;
    final subs = <StreamSubscription>[];
    controller.onListen = () {
      subs.add(watchStuckOperations().listen((ops) {
        stuck = ops.map((o) => '${o.entityType}:${o.clientId}').toSet().length;
        controller.add(stuck + conflicts);
      }));
      subs.add(isar.conflictRecords.where().watch(fireImmediately: true).listen((c) {
        conflicts = c.length;
        controller.add(stuck + conflicts);
      }));
    };
    controller.onCancel = () async {
      for (final sub in subs) {
        await sub.cancel();
      }
    };
    return controller.stream;
  }

  /// Where syncing stands, for the status card on Profile.
  Stream<SyncOverview> watchOverview() {
    final isar = IsarDatabase.instance.isar;
    final controller = StreamController<SyncOverview>();
    final subs = <StreamSubscription>[];
    String record(OutboxOperation o) => '${o.entityType}:${o.clientId}';
    void emit() {
      final ops = isar.outboxOperations.where().findAll();
      final stuck = {for (final o in ops) if (o.isStuck) record(o)};
      final waiting = {for (final o in ops) if (!o.isStuck) record(o)}.difference(stuck);
      final states = {for (final s in isar.syncStates.where().findAll()) s.entityType: s.lastPulledAt};
      DateTime? oldest;
      var complete = true;
      for (final type in _pullOrder) {
        final at = states[type];
        if (at == null) {
          complete = false;
        } else if (oldest == null || at.isBefore(oldest)) {
          oldest = at;
        }
      }
      controller.add(SyncOverview(
        needsYou: stuck.length + isar.conflictRecords.where().count(),
        waiting: waiting.length,
        offline: _wasOffline,
        syncing: _isSyncing,
        failed: _lastSyncFailed || ops.any((o) => o.outboxStatus == OutboxStatus.failed.name),
        lastCheckedAt: complete ? oldest : null,
      ));
    }

    controller.onListen = () {
      emit();
      for (final changes in <Stream<void>>[
        isar.outboxOperations.where().watch(),
        isar.conflictRecords.where().watch(),
        isar.syncStates.where().watch(),
        _statusChanged.stream,
      ]) {
        subs.add(changes.listen((_) => emit()));
      }
    };
    controller.onCancel = () async {
      for (final sub in subs) {
        await sub.cancel();
      }
    };
    return controller.stream;
  }

  /// Queues a rejected or dead change again, with the record as it is now
  /// (the user may have fixed it since). Call [triggerSync] to push it.
  Future<void> retryStuckOperation(int opId) async {
    final isar = IsarDatabase.instance.isar;
    isar.write((isar) {
      final op = isar.outboxOperations.get(opId);
      if (op == null || !op.isStuck) return;
      final row = _findRow(isar, op.entityType, op.clientId);
      if (row != null && op.operationType != 'delete') {
        op.payloadJson = _payloadWith(op.entityType, _syncJsonOf(row), const {}, [op.payloadJson]);
      }
      op
        ..outboxStatus = OutboxStatus.queued.name
        ..attemptCount = 0
        ..lastError = null
        ..nextRetryAt = DateTime.now().toUtc();
      isar.outboxOperations.put(op);
      if (row != null) {
        row.syncStatus = switch (op.operationType) {
          'delete' => SyncStatus.pendingDelete.name,
          'create' => SyncStatus.pendingCreate.name,
          _ => SyncStatus.pendingUpdate.name,
        };
        _putRow(isar, row);
      }
    });
  }

  /// Drops a rejected or dead change. A record the server never had is
  /// removed from this device; one it has goes back to the server's copy on
  /// the next sync.
  Future<void> discardStuckOperation(int opId) async {
    final isar = IsarDatabase.instance.isar;
    isar.write((isar) {
      final op = isar.outboxOperations.get(opId);
      if (op == null || !op.isStuck) return;
      isar.outboxOperations.delete(op.id);
      final stillPending = isar.outboxOperations
          .where()
          .clientIdEqualTo(op.clientId)
          .findAll()
          .any((o) => o.entityType == op.entityType);
      final row = _findRow(isar, op.entityType, op.clientId);
      if (row == null || stillPending) return;
      if (row.serverId == null) {
        row
          ..isDeleted = true
          ..dirty = false
          ..syncStatus = SyncStatus.synced.name;
      } else {
        // Version 0 lets the next full pull overwrite the local copy.
        row
          ..isDeleted = false
          ..dirty = false
          ..version = 0
          ..syncStatus = SyncStatus.synced.name;
        final state = isar.syncStates.where().entityTypeEqualTo(op.entityType).findFirst();
        if (state != null) {
          state
            ..lastPulledCursor = null
            ..lastPulledAt = null;
          isar.syncStates.put(state);
        }
      }
      _putRow(isar, row);
      AccountBalances.recomputeAll(isar);
    });
  }

  bool _suspended = false;

  /// Bumped by [suspend]. A cycle started under an older session stops before
  /// its next request or write instead of being waited for.
  int _session = 0;
  static const _sessionKey = #syncSession;

  void _checkSession() {
    final mine = Zone.current[_sessionKey];
    if (mine != null && mine != _session) throw const _SyncCancelled();
  }

  /// Stops syncing at once. Used on sign-out so neither a debounced nor a
  /// running sync can refill the wiped database with the previous user's data,
  /// even after the next user's [resume]. The returned future completes when
  /// the request in flight, if any, is done; sign-out does not wait for it.
  Future<void> suspend() async {
    _suspended = true;
    _session++;
    _runAgain = false;
    _debounceTimer?.cancel();
    final running = _currentSync;
    _currentSync = null;
    _isSyncing = false;
    // The next person to sign in starts clean.
    _lastSyncFailed = false;
    if (running != null) await running.future;
  }

  void resume() => _suspended = false;

  Future<bool> _runExclusive({required bool forcePull}) async {
    if (_suspended) return false;
    if (_currentSync != null) return _currentSync!.future;
    final completer = Completer<bool>();
    _currentSync = completer;
    _isSyncing = true;
    _statusChanged.add(null);
    var ok = true;
    var cancelled = false;
    try {
      ok = await runZoned(
        () => runSyncCycle(forcePull: forcePull),
        zoneValues: {_sessionKey: _session},
      );
    } on _SyncCancelled {
      ok = false;
      cancelled = true;
    } catch (e) {
      debugPrint('SyncEngine: Error in sync cycle: $e');
      ok = false;
    } finally {
      // After a suspend these belong to the next session's cycle.
      if (identical(_currentSync, completer)) {
        _isSyncing = false;
        _currentSync = null;
        if (!cancelled) _lastSyncFailed = !ok;
        _statusChanged.add(null);
        if (_runAgain) {
          _runAgain = false;
          triggerSync();
        }
      }
      completer.complete(ok);
    }
    return ok;
  }

  /// Returns false if any pull failed (e.g. offline).
  Future<bool> runSyncCycle({bool forcePull = false}) async {
    await _requeueOrphanedInFlight();
    bool hasPendingWork = true;
    int maxCycles = 5;
    int cycles = 0;
    var allPullsOk = true;
    if (!await _fetchUnknownFields()) return false;

    while (hasPendingWork && cycles < maxCycles) {
      cycles++;
      final pushedCount = await pushPendingOutbox();
      if (_lastPushHitNetworkError) {
        // Pulling would wait out the same timeout for every entity type.
        allPullsOk = false;
        break;
      }
      final pull = await _pullAll(force: forcePull || cycles > 1);
      allPullsOk = allPullsOk && pull.ok;
      hasPendingWork = pushedCount > 0 || pull.count > 0;
    }
    _checkSession();
    // Pulled transactions and opening balances change derived balances.
    final isar = IsarDatabase.instance.isar;
    await isar.writeAsync((isar) => AccountBalances.recomputeAll(isar));
    return allPullsOk;
  }

  /// Fields older versions of the app did not keep. Empty in a record they
  /// left behind means "not known here", not "none".
  static const _maybeUnknown = {
    'account': ['institution', 'statementDay', 'dueDay'],
    'expense': ['transferAccountId'],
  };

  /// In a queued payload: the fields the user emptied. Never sent.
  static const _clearedKey = '_cleared';

  static bool _isBlank(Object? v) => v == null || v == '';

  /// The fields among [_maybeUnknown] that a change from [before] to [after]
  /// empties. For [enqueue], so the empty value is sent.
  static Set<String> clearedBy(String entityType, Map<String, dynamic> before, Map<String, dynamic> after) => {
        for (final k in _maybeUnknown[entityType] ?? const <String>[])
          if (!_isBlank(before[k]) && _isBlank(after[k])) k,
      };

  /// For a version the user chose with its empty fields in view.
  static Set<String> allCleared(String entityType) => {...?_maybeUnknown[entityType]};

  /// Every empty field of [payload] that may be unknown rather than none.
  /// Only a transfer can have an account it went to; elsewhere empty is right.
  static List<String> _unknownIn(String entityType, Map<String, dynamic> payload) => [
        for (final k in _maybeUnknown[entityType] ?? const <String>[])
          if (_isBlank(payload[k]) &&
              !((payload[_clearedKey] as List?)?.contains(k) ?? false) &&
              (k != 'transferAccountId' || payload['categoryId'] == 'transfers'))
            k,
      ];

  /// What goes to the server for a queued change: without the fields this
  /// phone doesn't know, which the server then leaves alone.
  static Map<String, dynamic> _wirePayload(OutboxOperation op) {
    final payload = Map<String, dynamic>.from(jsonDecode(op.payloadJson) as Map);
    _unknownIn(op.entityType, payload).forEach(payload.remove);
    return payload..remove(_clearedKey);
  }

  /// [payload] with the fields emptied by it or by [earlier] payloads of the
  /// same waiting change, unless they were filled in again.
  static String _payloadWith(String entityType, Map<String, dynamic> payload, Set<String> cleared,
      [Iterable<String> earlier = const []]) {
    final all = {
      ...cleared,
      for (final e in earlier) ...((jsonDecode(e) as Map)[_clearedKey] as List? ?? const []).cast<String>(),
    };
    final still = [for (final k in _maybeUnknown[entityType] ?? const <String>[]) if (all.contains(k) && _isBlank(payload[k])) k];
    return jsonEncode({...payload, if (still.isNotEmpty) _clearedKey: still});
  }

  /// Marks, among the pull states, that [_fetchUnknownFields] was done.
  static const _fetchedMark = 'unknown_fields_1';

  /// Once, before the first upload after an upgrade: fetches accounts and
  /// transactions and fills in what an older version did not keep. A server
  /// that reads a missing field as "empty" would otherwise lose it. False if
  /// it could not be finished; then nothing may be uploaded yet.
  Future<bool> _fetchUnknownFields() async {
    final isar = IsarDatabase.instance.isar;
    if (isar.syncStates.where().entityTypeEqualTo(_fetchedMark).findFirst() != null) return true;
    final known = {
      'account': isar.accountCollections.where().findAll().any((r) => r.serverId != null),
      'expense': isar.expenseCollections.where().findAll().any((r) => r.serverId != null),
    };
    try {
      for (final type in known.keys.where((t) => known[t]!)) {
        String? cursor;
        for (var page = 0; page < _maxPagesPerPull; page++) {
          _checkSession();
          final result = await _apiClient.pull(type, cursor, limit: _pageSize);
          _checkSession();
          final records = (result['records'] as List? ?? const []).whereType<Map>().toList();
          isar.write((isar) {
            for (final r in records) {
              try {
                _fillUnknown(isar, type, Map<String, dynamic>.from(r));
              } catch (e) {
                debugPrint('SyncEngine: skipped $type record ${r['clientId']}: $e');
              }
            }
          });
          final received = records.length + (result['tombstones'] as List? ?? const []).length;
          final next = result['nextCursor'] as String?;
          if (!(result['hasMore'] as bool? ?? received >= _pageSize) || received == 0 || next == cursor) break;
          cursor = next;
        }
      }
    } on _SyncCancelled {
      rethrow;
    } catch (e) {
      debugPrint('SyncEngine: could not fetch what an older version left out: $e');
      return false;
    }
    isar.write((isar) => isar.syncStates.put(SyncState()
      ..id = isar.syncStates.autoIncrement()
      ..entityType = _fetchedMark
      ..lastPulledAt = DateTime.now().toUtc()));
    return true;
  }

  void _fillUnknown(Isar isar, String entityType, Map<String, dynamic> remote) {
    final row = _findRow(isar, entityType, remote['clientId'] as String? ?? '');
    if (row == null || row.isDeleted || remote['isDeleted'] == true) return;
    final server = Map<String, dynamic>.from(remote['payload'] as Map);
    final ops = [
      for (final o in isar.outboxOperations.where().clientIdEqualTo(row.clientId).findAll())
        if (o.entityType == entityType && o.operationType != 'delete') o,
    ];
    final waiting = {for (final o in ops) o: Map<String, dynamic>.from(jsonDecode(o.payloadJson) as Map)};
    // Emptied here since the upgrade: that is known.
    final cleared = {for (final p in waiting.values) ...(p[_clearedKey] as List? ?? const []).cast<String>()};
    final local = {..._syncJsonOf(row), _clearedKey: cleared.toList()};
    final found = {
      for (final k in _unknownIn(entityType, local))
        if (!_isBlank(server[k])) k: server[k],
    };
    if (found.isEmpty) return;
    switch (row) {
      case AccountCollection r:
        r
          ..institution = found['institution'] as String? ?? r.institution
          ..statementDay = (found['statementDay'] as num?)?.toInt() ?? r.statementDay
          ..dueDay = (found['dueDay'] as num?)?.toInt() ?? r.dueDay;
      case ExpenseCollection r:
        r.transferAccountId = found['transferAccountId'] as String? ?? r.transferAccountId;
    }
    _putRow(isar, row);
    for (final MapEntry(key: op, value: payload) in waiting.entries) {
      for (final k in _unknownIn(entityType, payload)) {
        if (found.containsKey(k)) payload[k] = found[k];
      }
      isar.outboxOperations.put(op..payloadJson = jsonEncode(payload));
    }
  }

  static final _never = DateTime.fromMillisecondsSinceEpoch(0).toUtc();

  /// Whether the server may already have this change: it was sent, whatever
  /// came back. Such a change is sent again exactly as it was, so the server
  /// can recognise it; a later edit waits behind it.
  static bool _wasSent(OutboxOperation op) =>
      op.outboxStatus == OutboxStatus.inFlight.name || op.lastAttemptAt.isAfter(_never);

  /// Changes to one record that are still to be sent, oldest first.
  static List<OutboxOperation> _waitingOps(Isar isar, String entityType, String clientId) => [
        for (final o in isar.outboxOperations.where().clientIdEqualTo(clientId).findAll())
          if (o.entityType == entityType && !o.isStuck) o,
      ]..sort((a, b) => a.id.compareTo(b.id));

  /// Queues a change to a record, inside the Isar write that makes it.
  ///
  /// A record has one waiting change, holding its latest data. The server
  /// takes a second CREATE for a replay and drops it, and answers "conflict"
  /// to a second UPDATE made from the same version. Only a change that was
  /// already sent, or a delete, is left as it is.
  static void enqueue({
    required Isar isar,
    required String entityType,
    required String clientId,
    required String operationType,
    required Map<String, dynamic> payload,
    Set<String> cleared = const {},
  }) {
    final last = _waitingOps(isar, entityType, clientId).lastOrNull;
    if (last != null && !_wasSent(last)) {
      if (operationType == 'delete' && last.operationType == 'update') {
        isar.outboxOperations.delete(last.id);
      } else if (operationType != 'delete' && last.operationType != 'delete') {
        isar.outboxOperations.put(last..payloadJson = _payloadWith(entityType, payload, cleared, [last.payloadJson]));
        return;
      }
    }

    isar.outboxOperations.put(OutboxOperation(
      id: isar.outboxOperations.autoIncrement(),
      entityType: entityType,
      clientId: clientId,
      operationType: operationType,
      payloadJson: _payloadWith(entityType, payload, cleared),
      createdAt: DateTime.now().toUtc(),
      attemptCount: 0,
      lastAttemptAt: _never,
      nextRetryAt: DateTime.now().toUtc(),
      outboxStatus: OutboxStatus.queued.name,
    ));
  }

  /// The next change to send for a record, or null. Folds the separate edits
  /// that earlier versions of the app queued into one. Call inside an Isar
  /// write.
  static OutboxOperation? _nextOp(Isar isar, String entityType, String clientId) {
    final ops = _waitingOps(isar, entityType, clientId);
    if (ops.isEmpty || _wasSent(ops.first) || ops.first.operationType == 'delete') return ops.firstOrNull;
    final edits = ops.takeWhile((o) => o.operationType != 'delete').toList();
    if (edits.length == 1) return edits.single;
    // Some of these may have been sent before the app was closed. An UPDATE
    // adds a record the server doesn't have, and asks the user where a CREATE
    // would quietly lose to a newer copy.
    final op = edits.first
      ..operationType = 'update'
      ..payloadJson = _payloadWith(
          entityType, jsonDecode(edits.last.payloadJson), const {}, [for (final o in edits) o.payloadJson]);
    isar.outboxOperations.put(op);
    for (final o in edits.skip(1)) {
      isar.outboxOperations.delete(o.id);
    }
    return op;
  }

  /// Backoff before retry number [attemptCount]: 2s doubling, capped at 5 min
  /// (before jitter).
  @visibleForTesting
  static Duration retryDelay(int attemptCount) {
    const base = 2; // base delay in seconds
    const maxDelay = 300; // cap at 5 minutes
    // Shifting past ~62 overflows; the cap is reached long before.
    final delaySecs = (base * (1 << attemptCount.clamp(0, 20))).clamp(base, maxDelay);
    return Duration(seconds: delaySecs);
  }

  DateTime _calculateNextRetryAt(int attemptCount) {
    final jitter = Duration(seconds: DateTime.now().millisecond % 5);
    return DateTime.now().toUtc().add(retryDelay(attemptCount) + jitter);
  }

  /// Cycles never overlap, so an op still marked inFlight when a cycle starts
  /// was abandoned (app killed mid-push). Re-queue it; the server dedupes
  /// replayed creates by clientId.
  Future<void> _requeueOrphanedInFlight() async {
    final isar = IsarDatabase.instance.isar;
    final orphaned = await isar.outboxOperations
        .where()
        .outboxStatusEqualTo(OutboxStatus.inFlight.name)
        .findAll();
    if (orphaned.isEmpty) return;
    isar.write((isar) {
      for (final op in orphaned) {
        op.outboxStatus = OutboxStatus.queued.name;
        // Earlier versions did not note when they sent it.
        if (!_wasSent(op)) op.lastAttemptAt = DateTime.now().toUtc();
        isar.outboxOperations.put(op);
      }
    });
  }

  bool _lastPushHitNetworkError = false;

  // Push pending outbox mutations in FIFO order per entity type
  Future<int> pushPendingOutbox() async {
    _lastPushHitNetworkError = false;
    final isar = IsarDatabase.instance.isar;
    final now = DateTime.now().toUtc();

    // Find all queued or failed operations where nextRetryAt <= now.
    // Rejected and dead operations wait for the user (retry or discard).
    final ops = await isar.outboxOperations
        .where()
        .outboxStatusEqualTo(OutboxStatus.queued.name)
        .or()
        .outboxStatusEqualTo(OutboxStatus.failed.name)
        .and()
        .nextRetryAtLessThan(now)
        .sortByCreatedAt()
        .findAll();

    if (ops.isEmpty) return 0;

    // The records with something to send, by entity type
    final records = <String, Set<String>>{};
    for (final op in ops) {
      records.putIfAbsent(op.entityType, () => {}).add(op.clientId);
    }

    int processedCount = 0;
    // Accounts first: transactions refer to them, and a long queue of
    // transactions must not hold back a balance the user just set.
    final types = records.keys.toList()
      ..sort((a, b) => _pullOrder.indexOf(a).compareTo(_pullOrder.indexOf(b)));
    for (final type in types) {
      final queue = records[type]!.toList();
      while (queue.isNotEmpty) {
        final ids = queue.take(pushBatchSize).toList();
        queue.removeRange(0, ids.length);
        _checkSession();
        // Read just before sending: a change made while an earlier batch was
        // on its way must not be replaced by an old copy of the queue.
        final batch = isar.write((isar) => [for (final id in ids) ?_nextOp(isar, type, id)]);
        if (batch.isEmpty) continue;
        final outcome = await _pushChunk(type, batch);
        processedCount += outcome.processed;
        if (outcome.networkError) {
          // The server is unreachable: the rest would only wait out the same
          // timeout. They stay queued for the next cycle.
          debugPrint('SyncEngine: server unreachable, stopping the push');
          _lastPushHitNetworkError = true;
          return processedCount;
        }
        // One change per record at a time: the next one builds on the version
        // this one was given. A failed one is tried again after its pause.
        for (final op in batch) {
          final waiting = _waitingOps(isar, type, op.clientId);
          if (waiting.isNotEmpty && waiting.first.id != op.id) queue.add(op.clientId);
        }
      }
    }
    return processedCount;
  }

  /// The server handles a batch one change at a time. Sending the whole queue
  /// at once outlasted the timeout, and the same oversized request was then
  /// retried forever. Small batches are each saved as they succeed.
  @visibleForTesting
  static const pushBatchSize = 20;

  /// Pushes [batch] for one entity type. A 4xx answer (other than 408/429 and
  /// auth errors) means the server refuses something in the batch: the batch
  /// is split in half until the refused operation is isolated and rejected,
  /// so one bad record no longer holds back the rest.
  Future<_PushOutcome> _pushChunk(String entityType, List<OutboxOperation> batch) async {
    _checkSession();
    final isar = IsarDatabase.instance.isar;

    // Set status to inFlight
    isar.write((isar) {
      for (final op in batch) {
        op.outboxStatus = OutboxStatus.inFlight.name;
        op.lastAttemptAt = DateTime.now().toUtc();
        isar.outboxOperations.put(op);
      }
    });

    // Prepare API batch payload
    final pushPayloads = <Map<String, dynamic>>[];
    for (final op in batch) {
      final row = _findRow(isar, entityType, op.clientId);
      // The server has it by now: this is a change to it, not a new record.
      if (op.operationType == 'create' && row?.serverId != null) op.operationType = 'update';
      pushPayloads.add({
        'clientId': op.clientId,
        'operationType': op.operationType.toUpperCase(), // CREATE, UPDATE, DELETE
        'payload': op.operationType == 'delete' ? {} : _wirePayload(op),
        'clientVersion': row?.version ?? 1,
      });
    }

    final List<Map<String, dynamic>> results;
    try {
      results = await _apiClient.pushBatch(entityType, pushPayloads);
      _checkSession();
    } catch (e) {
      _checkSession();
      final kind = classifyPushError(e);
      debugPrint('SyncEngine: Batch push failed for $entityType ($kind): $e');
      if (kind == PushErrorKind.rejected) {
        if (batch.length > 1) {
          final mid = batch.length ~/ 2;
          final first = await _pushChunk(entityType, batch.sublist(0, mid));
          if (first.networkError) {
            _markRetry(batch.sublist(mid), _describeError(e), countsTowardCap: false);
            return first;
          }
          final second = await _pushChunk(entityType, batch.sublist(mid));
          return _PushOutcome(first.processed + second.processed, networkError: second.networkError);
        }
        isar.write((isar) {
          final op = batch.single;
          op.outboxStatus = OutboxStatus.rejected.name;
          op.lastError = _describeError(e);
          op.lastAttemptAt = DateTime.now().toUtc();
          isar.outboxOperations.put(op);
          _flagLocalFailed(entityType, op.clientId);
        });
        return const _PushOutcome(1);
      }
      // Network and auth problems keep backing off forever; server failures
      // count toward the cap and end in the dead state.
      _markRetry(batch, _describeError(e), countsTowardCap: kind == PushErrorKind.server);
      return _PushOutcome(0, networkError: kind == PushErrorKind.network || kind == PushErrorKind.auth);
    }

    var processedCount = 0;
    isar.write((isar) {
      // The server answers in request order. Matching by clientId gave every
      // op for the same record (create then update) the first op's result.
      final byPosition = results.length == batch.length;
      for (int i = 0; i < batch.length; i++) {
        final op = batch[i];
        var result = byPosition && results[i]['clientId'] == op.clientId
            ? results[i]
            : results.firstWhere(
                (r) => r['clientId'] == op.clientId,
                orElse: () => <String, dynamic>{},
              );

        if (result.isEmpty) {
          // Operation missing from result, retry later
          _retryOp(isar, op, 'Missing from the server response', countsTowardCap: true);
          continue;
        }

        // The answer to an earlier try got lost: the server already has this.
        if (result['status'] == 'conflict' && sameContent(_wirePayload(op), result['remotePayload'])) {
          // Its copy may hold more: fields this phone doesn't know or send.
          final theirs = Map<String, dynamic>.from(result['remotePayload'] as Map);
          result = {...result, 'status': 'applied', 'serverPayload': theirs};
          _fillUnknown(isar, entityType, {'clientId': op.clientId, 'payload': theirs});
        }

        final status = result['status'] as String? ?? 'rejected';
        if (status == 'applied') {
          final serverId = result['serverId'] as String?;
          final serverVersion = result['serverVersion'] as int?;
          final serverUpdatedAtStr = result['serverUpdatedAt'] as String?;

          if (serverId == null || serverVersion == null || serverUpdatedAtStr == null) {
            debugPrint('SyncEngine Warning: server response for clientId=${op.clientId} applied but missing server info. '
                'serverId=$serverId, version=$serverVersion, updatedAt=$serverUpdatedAtStr');
            _retryOp(isar, op, 'Incomplete server response', countsTowardCap: true);
            continue;
          }

          // An edit pushed onto a record deleted elsewhere: the server keeps
          // it deleted. Ask the user rather than dropping the edit.
          if (result['isDeleted'] == true && op.operationType == 'update') {
            final row = _findRow(isar, entityType, op.clientId);
            if (row != null && !row.isDeleted) {
              row
                ..serverId = serverId
                ..version = serverVersion
                ..serverUpdatedAt = DateTime.parse(serverUpdatedAtStr)
                ..syncStatus = SyncStatus.conflict.name;
              _putRow(isar, row);
              _raiseConflict(entityType, op.clientId, _syncJsonOf(row), {
                '__serverDeleted': true,
                '__serverId': serverId,
                '__serverVersion': serverVersion,
                '__serverUpdatedAt': serverUpdatedAtStr,
              });
              processedCount++;
              continue;
            }
          }

          // An edit made while this op was in flight is still queued: adopt
          // the new base version, but keep the record dirty and don't let
          // the server copy overwrite that newer local edit. Earlier rejected
          // or dead ops for the record are superseded by this one.
          final others = isar.outboxOperations
              .where()
              .clientIdEqualTo(op.clientId)
              .findAll()
              .where((o) => o.id != op.id && o.entityType == entityType)
              .toList();
          for (final stale in others.where((o) => o.isStuck && o.id < op.id)) {
            isar.outboxOperations.delete(stale.id);
          }
          final laterOpQueued = others.any((o) => !o.isStuck);
          // The first try was added and then changed elsewhere: the waiting
          // edit was not made from that version, so the server must compare.
          final changedElsewhere = laterOpQueued &&
              result['serverPayload'] is Map &&
              !sameContent(_wirePayload(op), result['serverPayload']);

          // Changed elsewhere too, in fields this phone did not send: stay one
          // version behind, so the next pull brings them.
          final base = _findRow(isar, entityType, op.clientId)?.version ?? serverVersion;
          final missedOne = !laterOpQueued && op.operationType == 'update' && serverVersion > base + 1;

          // Apply server versioning to local record
          _updateLocalMetadata(
            entityType,
            op.clientId,
            serverId: serverId,
            serverVersion: changedElsewhere ? 1 : (missedOne ? serverVersion - 1 : serverVersion),
            serverUpdatedAt: DateTime.parse(serverUpdatedAtStr),
            keepDirty: laterOpQueued,
          );

          // The server already had this record (e.g. re-import after a
          // reinstall). Its copy wins; a deleted one stays deleted.
          if (result['isDeleted'] == true) {
            _applyTombstone(entityType, op.clientId);
          } else if (!laterOpQueued && result['serverPayload'] is Map) {
            _applyServerRecord(entityType, {
              'id': serverId,
              'clientId': op.clientId,
              'version': serverVersion,
              'updatedAt': serverUpdatedAtStr,
              'payload': Map<String, dynamic>.from(result['serverPayload'] as Map),
            }, forceRemote: true);
          }

          // Delete outbox operation upon success
          isar.outboxOperations.delete(op.id);
          processedCount++;
        } else if (status == 'conflict') {
          final later = _waitingOps(isar, entityType, op.clientId).where((o) => o.id != op.id).toList();
          // Deleted here since: the delete that waits settles it.
          if (later.any((o) => o.operationType == 'delete')) {
            isar.outboxOperations.delete(op.id);
            processedCount++;
            continue;
          }
          // The conflict holds the record as it is now, later edits included.
          for (final o in later) {
            isar.outboxOperations.delete(o.id);
          }
          // Flag conflict state locally
          // Keep the server's identity with the conflict so "Keep mine" can
          // push on top of the current server version, and "Keep server"
          // can apply the full server record.
          _flagLocalConflict(entityType, op.clientId, {
            ...Map<String, dynamic>.from(result['remotePayload'] as Map? ?? {}),
            if (result['serverVersion'] != null) '__serverVersion': result['serverVersion'],
            if (result['serverId'] != null) '__serverId': result['serverId'],
            if (result['serverUpdatedAt'] != null) '__serverUpdatedAt': result['serverUpdatedAt'],
          });
          isar.outboxOperations.delete(op.id); // Conflict stops outbox retries (resolved manually)
          processedCount++;
        } else {
          // Validation rejected: keep the op (and the reason) so the user can
          // retry or discard it from the sync screen.
          op.outboxStatus = OutboxStatus.rejected.name;
          op.lastError = _rejectReason(result);
          op.lastAttemptAt = DateTime.now().toUtc();
          isar.outboxOperations.put(op);
          _flagLocalFailed(entityType, op.clientId);
          processedCount++;
        }
      }
    });
    return _PushOutcome(processedCount);
  }

  /// Whether the server's copy says the same as what was [sent]. Only fields
  /// both sides have count; balances and value dates are the server's own.
  @visibleForTesting
  static bool sameContent(Object? sent, Object? server) {
    if (sent is! Map || server is! Map) return false;
    return server.keys
        .where((k) => sent.containsKey(k) && !const {'currentBalance', 'valueUpdatedAt', 'createdAt'}.contains(k))
        .every((k) => _sameValue(sent[k], server[k]));
  }

  static bool _sameValue(Object? a, Object? b) {
    bool empty(Object? v) => v == null || v == '' || v == 0 || v == false || (v is List && v.isEmpty);
    if (a == b || (empty(a) && empty(b))) return true;
    if (a is List && b is List) {
      return a.length == b.length && [for (var i = 0; i < a.length; i++) _sameValue(a[i], b[i])].every((same) => same);
    }
    if (a is Map && b is Map) return {...a.keys, ...b.keys}.every((k) => _sameValue(a[k], b[k]));
    if (a is String && b is String) {
      final (x, y) = (DateTime.tryParse(a), DateTime.tryParse(b));
      return x != null && y != null && x.difference(y).inSeconds == 0;
    }
    return false;
  }

  static String _rejectReason(Map<String, dynamic> result) {
    for (final key in const ['reason', 'error', 'message']) {
      final value = result[key];
      if (value is String && value.isNotEmpty) return value;
    }
    return 'Rejected by the server';
  }

  static String _describeError(Object e) {
    if (e is DioException) {
      final code = e.response?.statusCode;
      final data = e.response?.data;
      final message = data is Map ? (data['message'] ?? data['error']) : null;
      final detail = message is List ? message.join(', ') : message?.toString();
      if (code != null) return 'HTTP $code${detail != null ? ': $detail' : ''}';
      return e.message ?? e.type.name;
    }
    return e.toString();
  }

  void _markRetry(List<OutboxOperation> ops, String error, {required bool countsTowardCap}) {
    IsarDatabase.instance.isar.write((isar) {
      for (final op in ops) {
        _retryOp(isar, op, error, countsTowardCap: countsTowardCap);
      }
    });
  }

  /// Backs [op] off for another attempt. Server-side failures count toward
  /// [OutboxOperation.maxAttempts]; past it the op is dead and its record is
  /// flagged as not synced. Network failures only back off.
  void _retryOp(Isar isar, OutboxOperation op, String error, {required bool countsTowardCap}) {
    op.attemptCount++;
    op.lastAttemptAt = DateTime.now().toUtc();
    op.lastError = error;
    if (countsTowardCap && op.attemptCount >= OutboxOperation.maxAttempts) {
      op.outboxStatus = OutboxStatus.dead.name;
      _flagLocalFailed(op.entityType, op.clientId);
    } else {
      op.outboxStatus = OutboxStatus.failed.name;
      op.nextRetryAt = _calculateNextRetryAt(op.attemptCount);
    }
    isar.outboxOperations.put(op);
  }

  // Accounts first: pulled expenses reference them.
  static const _pullOrder = [
    'account',
    'category',
    'expense',
    'loan',
    'investment',
    'budget',
    'category_rule',
  ];

  // Pull all entities from server
  Future<int> pullAllEntities({bool force = false}) async {
    return (await _pullAll(force: force)).count;
  }

  Future<({int count, bool ok})> _pullAll({bool force = false}) async {
    int totalPulled = 0;
    var ok = true;
    for (final entity in _pullOrder) {
      final res = await _pullEntityPages(entity, force: force);
      totalPulled += res.count;
      ok = ok && res.ok;
      // Unreachable server: don't wait out the timeout for every entity type.
      if (res.offline) break;
    }
    return (count: totalPulled, ok: ok);
  }

  Future<int> pullEntity(String entityType, {bool force = false}) async {
    return (await _pullEntityPages(entityType, force: force)).count;
  }

  static const _pageSize = 200;
  static const _maxPagesPerPull = 100;

  /// Pulls every page for [entityType] until the server reports no more
  /// changes. The 30s throttle only guards the start of a pull, never the
  /// pages after it (previously it cut a fresh install off after 200 rows).
  Future<({int count, bool ok, bool offline})> _pullEntityPages(String entityType, {bool force = false}) async {
    final isar = IsarDatabase.instance.isar;
    final existingState = await isar.syncStates.where().entityTypeEqualTo(entityType).findFirst();
    final state = existingState ?? (SyncState()
      ..id = isar.syncStates.autoIncrement()
      ..entityType = entityType);

    // Throttling: If we pulled this entity recently (e.g. within the last 30 seconds),
    // skip pulling it to conserve serverless execution instances, unless force is true.
    if (!force && state.lastPulledAt != null) {
      final elapsed = DateTime.now().toUtc().difference(state.lastPulledAt!);
      if (elapsed.inSeconds < 30) {
        return (count: 0, ok: true, offline: false);
      }
    }

    int total = 0;
    try {
      for (var page = 0; page < _maxPagesPerPull; page++) {
        _checkSession();
        final pullResult = await _apiClient.pull(entityType, state.lastPulledCursor, limit: _pageSize);
        _checkSession();
        // Malformed entries are skipped below rather than failing the page.
        final rawRecords = pullResult['records'] as List? ?? const [];
        final rawTombstones = pullResult['tombstones'] as List? ?? const [];
        final records = rawRecords.whereType<Map>().map((r) => Map<String, dynamic>.from(r)).toList();
        final tombstones = rawTombstones.whereType<String>().toList();
        final malformed = (rawRecords.length - records.length) + (rawTombstones.length - tombstones.length);
        if (malformed > 0) {
          debugPrint('SyncEngine: skipped $malformed malformed $entityType entries in a pulled page');
        }
        final nextCursor = pullResult['nextCursor'] as String?;
        final received = rawRecords.length + rawTombstones.length;
        // Older servers don't send hasMore; a full page means there may be more.
        final hasMore = pullResult['hasMore'] as bool? ?? received >= _pageSize;

        isar.write((isar) {
          // Each record is applied on its own: one the app can't parse (bad
          // date, wrong type) is logged and skipped instead of failing the
          // whole page, which used to stop this entity type syncing forever.
          // The cursor still moves past it.
          // 1. Process deletions
          for (final tombstoneId in tombstones) {
            try {
              _applyTombstone(entityType, tombstoneId);
            } catch (e) {
              debugPrint('SyncEngine: skipped $entityType tombstone $tombstoneId: $e');
            }
          }

          // 2. Process updates / conflict resolution
          for (final record in records) {
            try {
              _applyServerRecord(entityType, record);
            } catch (e) {
              debugPrint('SyncEngine: skipped $entityType record ${record['clientId'] ?? record['id']}: $e');
            }
          }

          // 3. Save sync cursor
          if (received > 0) state.lastPulledCursor = nextCursor;
          state.lastPulledAt = DateTime.now().toUtc();
          isar.syncStates.put(state);
        });

        total += received;
        if (!hasMore || received == 0) break;
      }
      return (count: total, ok: true, offline: false);
    } catch (e) {
      _checkSession();
      debugPrint('SyncEngine: Pull failed for $entityType: $e');
      return (count: total, ok: false, offline: classifyPushError(e) == PushErrorKind.network);
    }
  }

  void _applyTombstone(String entityType, String clientId) {
    final isar = IsarDatabase.instance.isar;
    final existing = _findRow(isar, entityType, clientId);
    if (existing != null && existing.dirty && !existing.isDeleted) {
      // Deleted elsewhere, edited here and not yet pushed: a conflict.
      existing.syncStatus = SyncStatus.conflict.name;
      _putRow(isar, existing);
      _raiseConflict(entityType, clientId, _syncJsonOf(existing), {
        '__serverDeleted': true,
        if (existing.serverId != null) '__serverId': existing.serverId,
      });
      return;
    }
    if (entityType == 'expense') {
      final local = isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local != null) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.expenseCollections.put(local);
      } else {
        // Keep a deleted placeholder so an SMS the user deleted on a previous
        // install is not offered again by the inbox scan.
        final placeholder = ExpenseCollection.fromDomain(
          Expense(
            id: clientId,
            amount: 0,
            category: '',
            date: DateTime.fromMillisecondsSinceEpoch(0),
            createdAt: DateTime.fromMillisecondsSinceEpoch(0),
          ),
          syncStatus: SyncStatus.synced,
          dirty: false,
          isDeleted: true,
        )..id = isar.expenseCollections.autoIncrement();
        isar.expenseCollections.put(placeholder);
      }
    } else if (entityType == 'loan') {
      final local = isar.loanCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local != null) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.loanCollections.put(local);
      }
    } else if (entityType == 'investment') {
      final local = isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local != null) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.investmentCollections.put(local);
      }
    } else if (entityType == 'budget') {
      final local = isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local != null) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.budgetCollections.put(local);
      }
    } else if (entityType == 'category_rule') {
      final local = isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local != null) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.categoryRuleCollections.put(local);
      }
    } else if (entityType == 'category') {
      final local = isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local != null) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.categoryCollections.put(local);
      }
    } else if (entityType == 'account') {
      final local = isar.accountCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local != null) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.accountCollections.put(local);
      }
    }
  }

  Map<String, dynamic> _convertRestJsonToFirestoreJson(Map<String, dynamic> map, List<String> dateKeys) {
    final newMap = Map<String, dynamic>.from(map);
    for (final key in dateKeys) {
      final val = newMap[key];
      if (val is String) {
        newMap[key] = Timestamp.fromDate(parseDay(val));
      }
    }
    return newMap;
  }

  /// "Keep server" on the conflict screen: applies the server's full record
  /// (every field, every entity type). Call inside an Isar write.
  void applyConflictServerCopy(String entityType, String clientId, Map<String, dynamic> stored) {
    if (stored['__serverDeleted'] == true) {
      // Accept the delete: drop the unsynced edits, then tombstone.
      final isar = IsarDatabase.instance.isar;
      _deleteOutboxOps(isar, entityType, clientId);
      final row = _findRow(isar, entityType, clientId);
      if (row != null) {
        row.dirty = false;
        _putRow(isar, row);
      }
      _applyTombstone(entityType, clientId);
      AccountBalances.recomputeAll(isar);
      return;
    }
    final payload = Map<String, dynamic>.from(stored)
      ..remove('__serverVersion')
      ..remove('__serverId')
      ..remove('__serverUpdatedAt');
    final serverId = stored['__serverId'] as String? ?? _localServerId(entityType, clientId);
    if (serverId == null) return;
    _applyServerRecord(entityType, {
      'id': serverId,
      'clientId': clientId,
      'version': stored['__serverVersion'] as int? ?? 1,
      'updatedAt': stored['__serverUpdatedAt'] as String? ?? DateTime.now().toUtc().toIso8601String(),
      'payload': payload,
    }, forceRemote: true);
    AccountBalances.recomputeAll(IsarDatabase.instance.isar);
  }

  String? _localServerId(String entityType, String clientId) {
    final isar = IsarDatabase.instance.isar;
    return switch (entityType) {
      'expense' => isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst()?.serverId,
      'loan' => isar.loanCollections.where().clientIdEqualTo(clientId).findFirst()?.serverId,
      'investment' => isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst()?.serverId,
      'budget' => isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst()?.serverId,
      'category_rule' => isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst()?.serverId,
      'category' => isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst()?.serverId,
      'account' => isar.accountCollections.where().clientIdEqualTo(clientId).findFirst()?.serverId,
      _ => null,
    };
  }

  void _applyServerRecord(String entityType, Map<String, dynamic> remote, {bool forceRemote = false}) {
    final isar = IsarDatabase.instance.isar;
    final clientId = remote['clientId'] as String?;
    final serverId = remote['id'] as String?;
    final remoteVersion = remote['version'] as int? ?? 1;
    final remoteUpdatedAtStr = remote['updatedAt'] as String?;
    final remoteIsDeleted = remote['isDeleted'] as bool? ?? false;

    if (clientId == null || serverId == null || remoteUpdatedAtStr == null) {
      debugPrint('SyncEngine Warning: skipping invalid remote record for $entityType: '
          'id=$serverId, clientId=$clientId, updatedAt=$remoteUpdatedAtStr');
      return;
    }

    final remoteUpdatedAt = DateTime.parse(remoteUpdatedAtStr);
    final remotePayload = Map<String, dynamic>.from(remote['payload'] ?? remote);
    // What a conflict stores as the server side: the payload plus the server
    // identity, so either choice can be applied later.
    final conflictServerPayload = {
      ...remotePayload,
      if (remoteIsDeleted) '__serverDeleted': true,
      '__serverId': serverId,
      '__serverVersion': remoteVersion,
      '__serverUpdatedAt': remoteUpdatedAtStr,
    };

    if (entityType == 'expense') {
      final local = isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local == null) {
        if (!remoteIsDeleted) {
          final converted = _convertRestJsonToFirestoreJson(remotePayload, ['date', 'createdAt']);
          final newId = isar.expenseCollections.autoIncrement();
          final newCol = ExpenseCollection.fromDomain(
            Expense.fromJson(converted, clientId),
            serverId: serverId,
            serverUpdatedAt: remoteUpdatedAt,
            syncStatus: SyncStatus.synced,
            version: remoteVersion,
            dirty: false,
          )..id = newId;
          isar.expenseCollections.put(newCol);
        }
        return;
      }

      final res = _resolve(forceRemote,
        entityType: entityType,
        localIsDirty: local.dirty,
        localVersion: local.version,
        localUpdatedAt: local.updatedAt,
        localIsDeleted: local.isDeleted,
        remoteVersion: remoteVersion,
        remoteUpdatedAt: remoteUpdatedAt,
        remoteIsDeleted: remoteIsDeleted,
        localPayload: local.toSyncJson(),
        remotePayload: remotePayload,
      );

      if (res.action == ConflictResolution.useRemote) {
        final converted = _convertRestJsonToFirestoreJson(remotePayload, ['date', 'createdAt']);
        final updatedCol = ExpenseCollection.fromDomain(
          Expense.fromJson(converted, clientId, defaultIsCountedAsSpend: local.isCountedAsSpend),
          serverId: serverId,
          serverUpdatedAt: remoteUpdatedAt,
          syncStatus: SyncStatus.synced,
          version: remoteVersion,
          dirty: false,
        )..id = local.id;
        isar.expenseCollections.put(updatedCol);
      } else if (res.action == ConflictResolution.delete) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.expenseCollections.put(local);
      } else if (res.action == ConflictResolution.conflict) {
        _raiseConflict(entityType, clientId, local.toSyncJson(), conflictServerPayload);
        local.syncStatus = SyncStatus.conflict.name;
        isar.expenseCollections.put(local);
      }
    } else if (entityType == 'loan') {
      final local = isar.loanCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local == null) {
        if (!remoteIsDeleted) {
          final converted = _convertRestJsonToFirestoreJson(remotePayload, ['repaymentDate', 'createdAt']);
          final newId = isar.loanCollections.autoIncrement();
          final newCol = LoanCollection.fromDomain(
            Loan.fromJson(converted, clientId),
            serverId: serverId,
            serverUpdatedAt: remoteUpdatedAt,
            syncStatus: SyncStatus.synced,
            version: remoteVersion,
            dirty: false,
          )..id = newId;
          isar.loanCollections.put(newCol);
        }
        return;
      }

      final res = _resolve(forceRemote,
        entityType: entityType,
        localIsDirty: local.dirty,
        localVersion: local.version,
        localUpdatedAt: local.updatedAt,
        localIsDeleted: local.isDeleted,
        remoteVersion: remoteVersion,
        remoteUpdatedAt: remoteUpdatedAt,
        remoteIsDeleted: remoteIsDeleted,
        localPayload: local.toSyncJson(),
        remotePayload: remotePayload,
      );

      if (res.action == ConflictResolution.useRemote) {
        final converted = _convertRestJsonToFirestoreJson(remotePayload, ['repaymentDate', 'createdAt']);
        final updatedCol = LoanCollection.fromDomain(
          Loan.fromJson(converted, clientId),
          serverId: serverId,
          serverUpdatedAt: remoteUpdatedAt,
          syncStatus: SyncStatus.synced,
          version: remoteVersion,
          dirty: false,
        )..id = local.id;
        isar.loanCollections.put(updatedCol);
      } else if (res.action == ConflictResolution.delete) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.loanCollections.put(local);
      } else if (res.action == ConflictResolution.conflict) {
        _raiseConflict(entityType, clientId, local.toSyncJson(), conflictServerPayload);
        local.syncStatus = SyncStatus.conflict.name;
        isar.loanCollections.put(local);
      }
    } else if (entityType == 'investment') {
      final local = isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local == null) {
        if (!remoteIsDeleted) {
          final converted = _convertRestJsonToFirestoreJson(remotePayload, ['startDate', 'maturityDate']);
          final newId = isar.investmentCollections.autoIncrement();
          final newCol = InvestmentCollection.fromDomain(
            Investment.fromJson(converted, clientId),
            serverId: serverId,
            serverUpdatedAt: remoteUpdatedAt,
            syncStatus: SyncStatus.synced,
            version: remoteVersion,
            dirty: false,
          )..id = newId;
          isar.investmentCollections.put(newCol);
        }
        return;
      }

      final res = _resolve(forceRemote,
        entityType: entityType,
        localIsDirty: local.dirty,
        localVersion: local.version,
        localUpdatedAt: local.updatedAt,
        localIsDeleted: local.isDeleted,
        remoteVersion: remoteVersion,
        remoteUpdatedAt: remoteUpdatedAt,
        remoteIsDeleted: remoteIsDeleted,
        localPayload: local.toSyncJson(),
        remotePayload: remotePayload,
      );

      if (res.action == ConflictResolution.useRemote) {
        final converted = _convertRestJsonToFirestoreJson(remotePayload, ['startDate', 'maturityDate']);
        final updatedCol = InvestmentCollection.fromDomain(
          Investment.fromJson(converted, clientId),
          serverId: serverId,
          serverUpdatedAt: remoteUpdatedAt,
          syncStatus: SyncStatus.synced,
          version: remoteVersion,
          dirty: false,
        )..id = local.id;
        isar.investmentCollections.put(updatedCol);
      } else if (res.action == ConflictResolution.delete) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.investmentCollections.put(local);
      } else if (res.action == ConflictResolution.conflict) {
        _raiseConflict(entityType, clientId, local.toSyncJson(), conflictServerPayload);
        local.syncStatus = SyncStatus.conflict.name;
        isar.investmentCollections.put(local);
      }
    } else if (entityType == 'budget') {
      final local = isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local == null) {
        if (!remoteIsDeleted) {
          final newId = isar.budgetCollections.autoIncrement();
          final newCol = BudgetCollection.create(
            clientId: clientId,
            month: remotePayload['month'] as String? ?? '',
            category: remotePayload['category'] as String? ?? 'Other',
            amountLimit: (remotePayload['limit'] as num? ?? 0.0).toDouble(),
            serverId: serverId,
            serverUpdatedAt: remoteUpdatedAt,
            syncStatus: SyncStatus.synced,
            version: remoteVersion,
            dirty: false,
          )..id = newId;
          isar.budgetCollections.put(newCol);
        }
        return;
      }

      final res = _resolve(forceRemote,
        entityType: entityType,
        localIsDirty: local.dirty,
        localVersion: local.version,
        localUpdatedAt: local.updatedAt,
        localIsDeleted: local.isDeleted,
        remoteVersion: remoteVersion,
        remoteUpdatedAt: remoteUpdatedAt,
        remoteIsDeleted: remoteIsDeleted,
        localPayload: local.toSyncJson(),
        remotePayload: remotePayload,
      );

      if (res.action == ConflictResolution.useRemote) {
        final updatedCol = BudgetCollection.create(
          clientId: clientId,
          month: remotePayload['month'] as String? ?? '',
          category: remotePayload['category'] as String? ?? 'Other',
          amountLimit: (remotePayload['limit'] as num? ?? 0.0).toDouble(),
          serverId: serverId,
          serverUpdatedAt: remoteUpdatedAt,
          syncStatus: SyncStatus.synced,
          version: remoteVersion,
          dirty: false,
        )..id = local.id;
        isar.budgetCollections.put(updatedCol);
      } else if (res.action == ConflictResolution.delete) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.budgetCollections.put(local);
      } else if (res.action == ConflictResolution.conflict) {
        _raiseConflict(entityType, clientId, local.toSyncJson(), conflictServerPayload);
        local.syncStatus = SyncStatus.conflict.name;
        isar.budgetCollections.put(local);
      }
    } else if (entityType == 'category_rule') {
      final local = isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local == null) {
        if (!remoteIsDeleted) {
          final newId = isar.categoryRuleCollections.autoIncrement();
          final newCol = CategoryRuleCollection.create(
            clientId: clientId,
            merchant: remotePayload['merchant'] as String? ?? '',
            category: remotePayload['category'] as String? ?? 'Other',
            categoryId: remotePayload['categoryId'] as String? ?? '',
            subcategoryId: remotePayload['subcategoryId'] as String? ?? '',
            serverId: serverId,
            serverUpdatedAt: remoteUpdatedAt,
            syncStatus: SyncStatus.synced,
            version: remoteVersion,
            dirty: false,
          )..id = newId;
          isar.categoryRuleCollections.put(newCol);
        }
        return;
      }

      final res = _resolve(forceRemote,
        entityType: entityType,
        localIsDirty: local.dirty,
        localVersion: local.version,
        localUpdatedAt: local.updatedAt,
        localIsDeleted: local.isDeleted,
        remoteVersion: remoteVersion,
        remoteUpdatedAt: remoteUpdatedAt,
        remoteIsDeleted: remoteIsDeleted,
        localPayload: local.toSyncJson(),
        remotePayload: remotePayload,
      );

      if (res.action == ConflictResolution.useRemote) {
        final updatedCol = CategoryRuleCollection.create(
          clientId: clientId,
          merchant: remotePayload['merchant'] as String? ?? '',
          category: remotePayload['category'] as String? ?? 'Other',
          categoryId: remotePayload['categoryId'] as String? ?? '',
          subcategoryId: remotePayload['subcategoryId'] as String? ?? '',
          serverId: serverId,
          serverUpdatedAt: remoteUpdatedAt,
          syncStatus: SyncStatus.synced,
          version: remoteVersion,
          dirty: false,
        )..id = local.id;
        isar.categoryRuleCollections.put(updatedCol);
      } else if (res.action == ConflictResolution.delete) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.categoryRuleCollections.put(local);
      } else if (res.action == ConflictResolution.conflict) {
        _raiseConflict(entityType, clientId, local.toSyncJson(), conflictServerPayload);
        local.syncStatus = SyncStatus.conflict.name;
        isar.categoryRuleCollections.put(local);
      }
    } else if (entityType == 'category') {
      final local = isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local == null) {
        if (!remoteIsDeleted) {
          final newCol = CategoryCollection.fromSyncJson(
            clientId,
            remotePayload,
            serverId: serverId,
            serverUpdatedAt: remoteUpdatedAt,
            version: remoteVersion,
          )..id = isar.categoryCollections.autoIncrement();
          isar.categoryCollections.put(newCol);
        }
        return;
      }

      final res = _resolve(forceRemote,
        entityType: entityType,
        localIsDirty: local.dirty,
        localVersion: local.version,
        localUpdatedAt: local.updatedAt,
        localIsDeleted: local.isDeleted,
        remoteVersion: remoteVersion,
        remoteUpdatedAt: remoteUpdatedAt,
        remoteIsDeleted: remoteIsDeleted,
        localPayload: local.toSyncJson(),
        remotePayload: remotePayload,
      );

      if (res.action == ConflictResolution.useRemote) {
        final updatedCol = CategoryCollection.fromSyncJson(
          clientId,
          remotePayload,
          serverId: serverId,
          serverUpdatedAt: remoteUpdatedAt,
          version: remoteVersion,
        )..id = local.id;
        isar.categoryCollections.put(updatedCol);
      } else if (res.action == ConflictResolution.delete) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.categoryCollections.put(local);
      } else if (res.action == ConflictResolution.conflict) {
        _raiseConflict(entityType, clientId, local.toSyncJson(), conflictServerPayload);
        local.syncStatus = SyncStatus.conflict.name;
        isar.categoryCollections.put(local);
      }
    } else if (entityType == 'account') {
      final local = isar.accountCollections.where().clientIdEqualTo(clientId).findFirst();
      if (local == null) {
        if (!remoteIsDeleted) {
          final converted = _convertRestJsonToFirestoreJson(remotePayload, ['createdAt']);
          final newId = isar.accountCollections.autoIncrement();
          final newCol = AccountCollection.fromDomain(
            Account.fromJson(converted, clientId),
            serverId: serverId,
            serverUpdatedAt: remoteUpdatedAt,
            syncStatus: SyncStatus.synced,
            version: remoteVersion,
            dirty: false,
          )..id = newId;
          isar.accountCollections.put(newCol);
        }
        return;
      }

      final res = _resolve(forceRemote,
        entityType: entityType,
        localIsDirty: local.dirty,
        localVersion: local.version,
        localUpdatedAt: local.updatedAt,
        localIsDeleted: local.isDeleted,
        remoteVersion: remoteVersion,
        remoteUpdatedAt: remoteUpdatedAt,
        remoteIsDeleted: remoteIsDeleted,
        localPayload: local.toSyncJson(),
        remotePayload: remotePayload,
      );

      if (res.action == ConflictResolution.useRemote) {
        final converted = _convertRestJsonToFirestoreJson(remotePayload, ['createdAt']);
        final updatedCol = AccountCollection.fromDomain(
          Account.fromJson({
            // Fields only the phone keeps: a server that leaves them out has
            // not cleared them.
            'institution': local.institution,
            'iconName': local.iconName,
            'isArchived': local.isArchived,
            ...converted,
          }, clientId).copyWith(balanceAsOf: local.balanceAsOf),
          serverId: serverId,
          serverUpdatedAt: remoteUpdatedAt,
          syncStatus: SyncStatus.synced,
          version: remoteVersion,
          dirty: false,
        )..id = local.id;
        isar.accountCollections.put(updatedCol);
      } else if (res.action == ConflictResolution.delete) {
        local.isDeleted = true;
        local.dirty = false;
        local.syncStatus = SyncStatus.synced.name;
        isar.accountCollections.put(local);
      } else if (res.action == ConflictResolution.conflict) {
        _raiseConflict(entityType, clientId, local.toSyncJson(), conflictServerPayload);
        local.syncStatus = SyncStatus.conflict.name;
        isar.accountCollections.put(local);
      }
    }
  }

  ResolutionResult _resolve(
    bool forceRemote, {
    required String entityType,
    required bool localIsDirty,
    required int localVersion,
    required DateTime localUpdatedAt,
    required bool localIsDeleted,
    required int remoteVersion,
    required DateTime remoteUpdatedAt,
    required bool remoteIsDeleted,
    required Map<String, dynamic> localPayload,
    required Map<String, dynamic> remotePayload,
  }) {
    if (forceRemote) return ResolutionResult(ConflictResolution.useRemote);
    return ConflictResolver.resolve(
      entityType: entityType,
      localIsDirty: localIsDirty,
      localVersion: localVersion,
      localUpdatedAt: localUpdatedAt,
      localIsDeleted: localIsDeleted,
      remoteVersion: remoteVersion,
      remoteUpdatedAt: remoteUpdatedAt,
      remoteIsDeleted: remoteIsDeleted,
      localPayload: localPayload,
      remotePayload: remotePayload,
    );
  }

  /// Entity types whose deleted-elsewhere record can be restored as a new
  /// record. Others are matched by more than their clientId on the server
  /// (budgets by month and category) or referenced by clientId from other
  /// records (categories), so a copy would not stick or would orphan those
  /// references. An account takes its transactions with it, see [_moveToCopy];
  /// the shared "Unassigned" one is made again when it is needed.
  static const restorableAfterRemoteDelete = {'expense', 'loan', 'investment', 'category_rule', 'account'};

  static bool canRestoreAfterRemoteDelete(String entityType, String clientId) =>
      restorableAfterRemoteDelete.contains(entityType) && clientId != 'default_bank';

  /// "Keep mine" for a record deleted on another device. The server never
  /// brings a deleted record back, so the local copy is pushed as a new
  /// record (new clientId) and the old one is tombstoned. Call inside an
  /// Isar write. Returns the new clientId, or null if it can't be restored.
  String? restoreDeletedAsNew(String entityType, String clientId) {
    if (!canRestoreAfterRemoteDelete(entityType, clientId)) return null;
    final isar = IsarDatabase.instance.isar;
    final copy = _findRow(isar, entityType, clientId);
    if (copy == null) return null;
    _deleteOutboxOps(isar, entityType, clientId);

    final newClientId = const Uuid().v4();
    switch (copy) {
      case ExpenseCollection r:
        r.id = isar.expenseCollections.autoIncrement();
      case LoanCollection r:
        r.id = isar.loanCollections.autoIncrement();
      case InvestmentCollection r:
        r.id = isar.investmentCollections.autoIncrement();
      case CategoryRuleCollection r:
        r.id = isar.categoryRuleCollections.autoIncrement();
      case AccountCollection r:
        _moveToCopy(isar, r, newClientId);
        r.id = isar.accountCollections.autoIncrement();
      default:
        return null;
    }
    copy
      ..clientId = newClientId
      ..serverId = null
      ..serverUpdatedAt = null
      ..version = 1
      ..dirty = true
      ..isDeleted = false
      ..syncStatus = SyncStatus.pendingCreate.name
      ..updatedAt = DateTime.now().toUtc();
    _putRow(isar, copy);
    enqueue(
      isar: isar,
      entityType: entityType,
      clientId: newClientId,
      operationType: 'create',
      payload: _syncJsonOf(copy),
    );

    final old = _findRow(isar, entityType, clientId);
    if (old != null) {
      old
        ..isDeleted = true
        ..dirty = false
        ..syncStatus = SyncStatus.synced.name;
      _putRow(isar, old);
    }
    return newClientId;
  }

  /// The transactions still on [account] here move to its copy, and the copy
  /// starts with the balance the user kept: the ones that were deleted with
  /// the account on the other device must not change it.
  void _moveToCopy(Isar isar, AccountCollection account, String newClientId) {
    final conflict = isar.conflictRecords.where().clientIdEqualTo(account.clientId).findFirst();
    final kept = conflict == null ? null : (jsonDecode(conflict.localPayloadJson) as Map)['currentBalance'] as num?;
    final ids = {account.clientId, if (account.serverId != null) account.serverId!};
    var before = 0.0;
    for (final t in isar.expenseCollections.where().isDeletedEqualTo(false).findAll()) {
      if (!ids.contains(t.accountId) && !ids.contains(t.transferAccountId)) continue;
      if (conflict != null && !t.createdAt.isAfter(conflict.conflictAt)) {
        before += AccountBalances.effectOn(account,
            amount: t.amount, accountId: t.accountId, transferAccountId: t.transferAccountId);
      }
      if (ids.contains(t.accountId)) t.accountId = newClientId;
      if (ids.contains(t.transferAccountId)) t.transferAccountId = newClientId;
      if (t.syncStatus == SyncStatus.conflict.name) {
        // Pushed, or not, by the user's own choice for that one.
        isar.expenseCollections.put(t);
        continue;
      }
      t
        ..dirty = true
        ..syncStatus = (t.serverId == null ? SyncStatus.pendingCreate : SyncStatus.pendingUpdate).name
        ..updatedAt = DateTime.now().toUtc();
      isar.expenseCollections.put(t);
      enqueue(
        isar: isar,
        entityType: 'expense',
        clientId: t.clientId,
        operationType: t.serverId == null ? 'create' : 'update',
        payload: t.toSyncJson(),
      );
    }
    if (kept != null) account.openingBalance = ((kept - before) * 100).roundToDouble() / 100;
  }

  SyncMetadataMixin? _findRow(Isar isar, String entityType, String clientId) {
    return switch (entityType) {
      'expense' => isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst(),
      'loan' => isar.loanCollections.where().clientIdEqualTo(clientId).findFirst(),
      'investment' => isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst(),
      'budget' => isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst(),
      'category_rule' => isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst(),
      'category' => isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst(),
      'account' => isar.accountCollections.where().clientIdEqualTo(clientId).findFirst(),
      _ => null,
    };
  }

  void _putRow(Isar isar, SyncMetadataMixin row) {
    switch (row) {
      case ExpenseCollection r:
        isar.expenseCollections.put(r);
      case LoanCollection r:
        isar.loanCollections.put(r);
      case InvestmentCollection r:
        isar.investmentCollections.put(r);
      case BudgetCollection r:
        isar.budgetCollections.put(r);
      case CategoryRuleCollection r:
        isar.categoryRuleCollections.put(r);
      case CategoryCollection r:
        isar.categoryCollections.put(r);
      case AccountCollection r:
        isar.accountCollections.put(r);
    }
  }

  Map<String, dynamic> _syncJsonOf(SyncMetadataMixin row) {
    return switch (row) {
      ExpenseCollection r => r.toSyncJson(),
      LoanCollection r => r.toSyncJson(),
      InvestmentCollection r => r.toSyncJson(),
      BudgetCollection r => r.toSyncJson(),
      CategoryRuleCollection r => r.toSyncJson(),
      CategoryCollection r => r.toSyncJson(),
      AccountCollection r => r.toSyncJson(),
      _ => <String, dynamic>{},
    };
  }

  void _deleteOutboxOps(Isar isar, String entityType, String clientId) {
    final ops = isar.outboxOperations.where().clientIdEqualTo(clientId).findAll();
    for (final op in ops.where((o) => o.entityType == entityType)) {
      isar.outboxOperations.delete(op.id);
    }
  }

  /// Records a conflict for the user to resolve. Pending pushes for the record
  /// are dropped: whichever side the user keeps is pushed (or applied) then.
  void _raiseConflict(
    String entityType,
    String clientId,
    Map<String, dynamic> localPayload,
    Map<String, dynamic> serverPayload,
  ) {
    _deleteOutboxOps(IsarDatabase.instance.isar, entityType, clientId);
    _saveConflictRecord(entityType, clientId, localPayload, serverPayload);
  }

  void _saveConflictRecord(
    String entityType,
    String clientId,
    Map<String, dynamic> localPayload,
    Map<String, dynamic> remotePayload,
  ) {
    final isar = IsarDatabase.instance.isar;
    // clientId is a unique index: a newer conflict for the record replaces the old one.
    final previous = isar.conflictRecords.where().clientIdEqualTo(clientId).findFirst();
    final newId = previous?.id ?? isar.conflictRecords.autoIncrement();
    final conf = ConflictRecord()
      ..id = newId
      ..entityType = entityType
      ..clientId = clientId
      ..localPayloadJson = jsonEncode(localPayload)
      ..serverPayloadJson = jsonEncode(remotePayload)
      ..conflictAt = DateTime.now().toUtc();
    isar.conflictRecords.put(conf);
  }

  /// Records the server id/version without marking the record synced.
  void _adoptServerIdentity(
    Isar isar,
    String entityType,
    String clientId,
    String serverId,
    int serverVersion,
    DateTime serverUpdatedAt,
  ) {
    SyncMetadataMixin? row;
    switch (entityType) {
      case 'expense':
        row = isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();
      case 'loan':
        row = isar.loanCollections.where().clientIdEqualTo(clientId).findFirst();
      case 'investment':
        row = isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst();
      case 'budget':
        row = isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst();
      case 'category_rule':
        row = isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst();
      case 'category':
        row = isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst();
      case 'account':
        row = isar.accountCollections.where().clientIdEqualTo(clientId).findFirst();
    }
    if (row == null) return;
    row
      ..serverId = serverId
      ..version = serverVersion
      ..serverUpdatedAt = serverUpdatedAt;
    switch (row) {
      case ExpenseCollection r:
        isar.expenseCollections.put(r);
      case LoanCollection r:
        isar.loanCollections.put(r);
      case InvestmentCollection r:
        isar.investmentCollections.put(r);
      case BudgetCollection r:
        isar.budgetCollections.put(r);
      case CategoryRuleCollection r:
        isar.categoryRuleCollections.put(r);
      case CategoryCollection r:
        isar.categoryCollections.put(r);
      case AccountCollection r:
        isar.accountCollections.put(r);
    }
  }

  void _updateLocalMetadata(
    String entityType,
    String clientId, {
    required String serverId,
    required int serverVersion,
    required DateTime serverUpdatedAt,
    bool keepDirty = false,
  }) {
    final isar = IsarDatabase.instance.isar;
    if (keepDirty) {
      _adoptServerIdentity(isar, entityType, clientId, serverId, serverVersion, serverUpdatedAt);
      return;
    }
    if (entityType == 'expense') {
      final res = isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.serverId = serverId;
        res.version = serverVersion;
        res.serverUpdatedAt = serverUpdatedAt;
        res.syncStatus = SyncStatus.synced.name;
        res.dirty = false;
        isar.expenseCollections.put(res);
      }
    } else if (entityType == 'loan') {
      final res = isar.loanCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.serverId = serverId;
        res.version = serverVersion;
        res.serverUpdatedAt = serverUpdatedAt;
        res.syncStatus = SyncStatus.synced.name;
        res.dirty = false;
        isar.loanCollections.put(res);
      }
    } else if (entityType == 'investment') {
      final res = isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.serverId = serverId;
        res.version = serverVersion;
        res.serverUpdatedAt = serverUpdatedAt;
        res.syncStatus = SyncStatus.synced.name;
        res.dirty = false;
        isar.investmentCollections.put(res);
      }
    } else if (entityType == 'budget') {
      final res = isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.serverId = serverId;
        res.version = serverVersion;
        res.serverUpdatedAt = serverUpdatedAt;
        res.syncStatus = SyncStatus.synced.name;
        res.dirty = false;
        isar.budgetCollections.put(res);
      }
    } else if (entityType == 'category_rule') {
      final res = isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.serverId = serverId;
        res.version = serverVersion;
        res.serverUpdatedAt = serverUpdatedAt;
        res.syncStatus = SyncStatus.synced.name;
        res.dirty = false;
        isar.categoryRuleCollections.put(res);
      }
    } else if (entityType == 'category') {
      final res = isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.serverId = serverId;
        res.version = serverVersion;
        res.serverUpdatedAt = serverUpdatedAt;
        res.syncStatus = SyncStatus.synced.name;
        res.dirty = false;
        isar.categoryCollections.put(res);
      }
    } else if (entityType == 'account') {
      final res = isar.accountCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.serverId = serverId;
        res.version = serverVersion;
        res.serverUpdatedAt = serverUpdatedAt;
        res.syncStatus = SyncStatus.synced.name;
        res.dirty = false;
        isar.accountCollections.put(res);
      }
    }
  }

  void _flagLocalConflict(String entityType, String clientId, Map<String, dynamic> remotePayload) {
    final isar = IsarDatabase.instance.isar;
    if (entityType == 'expense') {
      final res = isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.conflict.name;
        isar.expenseCollections.put(res);
        _saveConflictRecord(entityType, clientId, res.toSyncJson(), remotePayload);
      }
    } else if (entityType == 'loan') {
      final res = isar.loanCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.conflict.name;
        isar.loanCollections.put(res);
        _saveConflictRecord(entityType, clientId, res.toSyncJson(), remotePayload);
      }
    } else if (entityType == 'investment') {
      final res = isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.conflict.name;
        isar.investmentCollections.put(res);
        _saveConflictRecord(entityType, clientId, res.toSyncJson(), remotePayload);
      }
    } else if (entityType == 'budget') {
      final res = isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.conflict.name;
        isar.budgetCollections.put(res);
        _saveConflictRecord(entityType, clientId, res.toSyncJson(), remotePayload);
      }
    } else if (entityType == 'category_rule') {
      final res = isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.conflict.name;
        isar.categoryRuleCollections.put(res);
        _saveConflictRecord(entityType, clientId, res.toSyncJson(), remotePayload);
      }
    } else if (entityType == 'category') {
      final res = isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.conflict.name;
        isar.categoryCollections.put(res);
        _saveConflictRecord(entityType, clientId, res.toSyncJson(), remotePayload);
      }
    } else if (entityType == 'account') {
      final res = isar.accountCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.conflict.name;
        isar.accountCollections.put(res);
        _saveConflictRecord(entityType, clientId, res.toSyncJson(), remotePayload);
      }
    }
  }

  void _flagLocalFailed(String entityType, String clientId) {
    final isar = IsarDatabase.instance.isar;
    if (entityType == 'expense') {
      final res = isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.failed.name;
        isar.expenseCollections.put(res);
      }
    } else if (entityType == 'loan') {
      final res = isar.loanCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.failed.name;
        isar.loanCollections.put(res);
      }
    } else if (entityType == 'investment') {
      final res = isar.investmentCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.failed.name;
        isar.investmentCollections.put(res);
      }
    } else if (entityType == 'budget') {
      final res = isar.budgetCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.failed.name;
        isar.budgetCollections.put(res);
      }
    } else if (entityType == 'category_rule') {
      final res = isar.categoryRuleCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.failed.name;
        isar.categoryRuleCollections.put(res);
      }
    } else if (entityType == 'category') {
      final res = isar.categoryCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.failed.name;
        isar.categoryCollections.put(res);
      }
    } else if (entityType == 'account') {
      final res = isar.accountCollections.where().clientIdEqualTo(clientId).findFirst();
      if (res != null) {
        res.syncStatus = SyncStatus.failed.name;
        isar.accountCollections.put(res);
      }
    }
  }
}
