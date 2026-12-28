import 'package:dio/dio.dart';
import 'package:isar_plus/isar_plus.dart';

import 'package:fiscora/core/sync/collections/expense_collection.dart';
import 'package:fiscora/core/sync/collections/loan_collection.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_api_client.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_metadata.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/loans/models/loan_model.dart';

import 'rule_server.dart';

/// Test doubles and seed helpers for sync engine tests.

typedef PushHandler = Future<List<Map<String, dynamic>>> Function(
    String entityType, List<Map<String, dynamic>> ops);

/// Pushes and pulls go to [server], which follows the real server's rules.
/// [onPush] takes over the answers to pushes (a lost connection, an odd
/// answer); pages queued in [pages] are pulled before the server's own.
/// Records every call.
class FakeSyncApiClient implements SyncApiClient {
  final server = RuleServer();
  late PushHandler onPush = server.push;
  final Map<String, List<Map<String, dynamic>>> pages = {};
  final List<String> pushCalls = [];
  final List<String> pullCalls = [];
  Object? pullError;

  @override
  Future<List<Map<String, dynamic>>> pushBatch(String entityType, List<Map<String, dynamic>> operations) {
    pushCalls.add('$entityType:${operations.map((o) => o['clientId']).join(',')}');
    return onPush(entityType, operations);
  }

  @override
  Future<Map<String, dynamic>> pull(String entityType, String? sinceCursor, {int limit = 200}) async {
    pullCalls.add(entityType);
    if (pullError != null) throw pullError!;
    final queue = pages[entityType];
    if (queue == null || queue.isEmpty) return server.pull(entityType, sinceCursor, limit: limit);
    return queue.removeAt(0);
  }

  /// Set to answer with something else than what [server] has.
  List<Map<String, dynamic>>? removed;
  final List<String> restored = [];
  Object? restoreError;

  @override
  Future<List<Map<String, dynamic>>> removedAccounts() async => removed ?? server.removedAccounts();

  @override
  Future<void> restoreAccount(String serverId) async {
    if (restoreError != null) throw restoreError!;
    restored.add(serverId);
    server.restoreAccount(serverId);
  }

  @override
  Dio get dio => throw UnimplementedError();
}

DioException httpError(int status, {String path = '/sync'}) => DioException(
      requestOptions: RequestOptions(path: path),
      response: Response(
        requestOptions: RequestOptions(path: path),
        statusCode: status,
        data: {'message': 'HTTP $status from fake'},
      ),
      type: DioExceptionType.badResponse,
    );

DioException offline() => DioException(
      requestOptions: RequestOptions(path: '/sync'),
      type: DioExceptionType.connectionError,
      message: 'Connection refused',
    );

Map<String, dynamic> applied(String clientId, {int version = 1, bool isDeleted = false}) => {
      'clientId': clientId,
      'status': 'applied',
      'serverId': 'srv-$clientId',
      'serverVersion': version,
      'serverUpdatedAt': '2026-12-01T10:00:00.000Z',
      if (isDeleted) 'isDeleted': true,
    };

Isar get isar => IsarDatabase.instance.isar;

/// A local expense with an unsynced change and its queued outbox op.
void seedExpense(
  String clientId, {
  double amount = 100,
  String op = 'create',
  String? serverId,
  int version = 1,
}) {
  isar.write((isar) {
    final row = ExpenseCollection.fromDomain(
      Expense(
        id: clientId,
        amount: amount,
        category: 'Food',
        merchant: 'Cafe $clientId',
        date: DateTime.utc(2026, 12, 1),
        createdAt: DateTime.utc(2026, 12, 1),
      ),
      serverId: serverId,
      syncStatus: op == 'create' ? SyncStatus.pendingCreate : SyncStatus.pendingUpdate,
      version: version,
      dirty: true,
    )..id = isar.expenseCollections.autoIncrement();
    isar.expenseCollections.put(row);
    SyncEngine.enqueue(
      isar: isar,
      entityType: 'expense',
      clientId: clientId,
      operationType: op,
      payload: row.toSyncJson(),
    );
  });
}

void seedLoan(String clientId) {
  isar.write((isar) {
    final row = LoanCollection.fromDomain(
      Loan.fromJson({'lenderName': 'Bank', 'principal': 5000, 'status': 'ACTIVE'}, clientId),
      dirty: true,
    )..id = isar.loanCollections.autoIncrement();
    isar.loanCollections.put(row);
    SyncEngine.enqueue(
      isar: isar,
      entityType: 'loan',
      clientId: clientId,
      operationType: 'create',
      payload: row.toSyncJson(),
    );
  });
}

ExpenseCollection? expense(String clientId) =>
    isar.expenseCollections.where().clientIdEqualTo(clientId).findFirst();

List<OutboxOperation> outbox() => isar.outboxOperations.where().findAll();

