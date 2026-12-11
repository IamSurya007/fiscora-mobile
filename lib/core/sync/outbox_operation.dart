import 'package:isar_plus/isar_plus.dart';

part 'outbox_operation.g.dart';

enum OutboxStatus {
  queued,
  inFlight,
  /// Failed for a transient reason; retried after [OutboxOperation.nextRetryAt].
  failed,
  done,
  /// The server refused the operation (validation, 4xx). Not retried until the
  /// user asks; [OutboxOperation.lastError] says why.
  rejected,
  /// Gave up after [OutboxOperation.maxAttempts] server failures. Not retried
  /// until the user asks.
  dead,
}

@collection
class OutboxOperation {
  OutboxOperation({
    this.id = 0,
    required this.entityType,
    required this.clientId,
    required this.operationType,
    required this.payloadJson,
    required this.createdAt,
    required this.attemptCount,
    required this.lastAttemptAt,
    required this.nextRetryAt,
    required this.outboxStatus,
    this.lastError,
  });

  /// Server-side failures (5xx, malformed answers) allowed before an operation
  /// is marked [OutboxStatus.dead]. Network errors don't count.
  static const maxAttempts = 10;

  int id;
  late String entityType;
  late String clientId;
  late String operationType;
  late String payloadJson;
  late DateTime createdAt;
  int attemptCount;
  late DateTime lastAttemptAt;
  late DateTime nextRetryAt;
  late String outboxStatus;
  /// Why the last attempt failed (server reject reason or HTTP error).
  String? lastError;

  @ignore
  OutboxStatus get status {
    return OutboxStatus.values.firstWhere(
          (e) => e.name == outboxStatus,
      orElse: () => OutboxStatus.failed,
    );
  }

  /// Rejected or dead: waits for the user to retry or discard it.
  @ignore
  bool get isStuck =>
      outboxStatus == OutboxStatus.rejected.name || outboxStatus == OutboxStatus.dead.name;
}
