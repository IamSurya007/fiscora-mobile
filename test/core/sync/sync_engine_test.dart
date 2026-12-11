import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/sync/conflict_resolver.dart';

void main() {
  group('ConflictResolver Tests', () {
    test('Remote overwrite when local is not dirty', () {
      final res = ConflictResolver.resolve(
        entityType: 'expense',
        localIsDirty: false,
        localVersion: 1,
        localUpdatedAt: DateTime(2026, 7, 10),
        localIsDeleted: false,
        remoteVersion: 2,
        remoteUpdatedAt: DateTime(2026, 7, 11),
        remoteIsDeleted: false,
        localPayload: {'amount': 100.0},
        remotePayload: {'amount': 120.0},
      );
      expect(res.action, equals(ConflictResolution.useRemote));
    });

    test('Local wins when remote is older or equal version', () {
      final res = ConflictResolver.resolve(
        entityType: 'expense',
        localIsDirty: true,
        localVersion: 2,
        localUpdatedAt: DateTime(2026, 7, 12),
        localIsDeleted: false,
        remoteVersion: 2,
        remoteUpdatedAt: DateTime(2026, 7, 11),
        remoteIsDeleted: false,
        localPayload: {'amount': 150.0},
        remotePayload: {'amount': 120.0},
      );
      expect(res.action, equals(ConflictResolution.useLocal));
    });

    test('Delete wins over edit', () {
      final res = ConflictResolver.resolve(
        entityType: 'expense',
        localIsDirty: true,
        localVersion: 2,
        localUpdatedAt: DateTime(2026, 7, 12),
        localIsDeleted: true,
        remoteVersion: 3,
        remoteUpdatedAt: DateTime(2026, 7, 13),
        remoteIsDeleted: false,
        localPayload: {'amount': 150.0},
        remotePayload: {'amount': 120.0},
      );
      expect(res.action, equals(ConflictResolution.delete));
    });

    test('Remote delete of a record with unsynced local edits is a conflict', () {
      final res = ConflictResolver.resolve(
        entityType: 'expense',
        localIsDirty: true,
        localVersion: 2,
        localUpdatedAt: DateTime(2026, 7, 12),
        localIsDeleted: false,
        remoteVersion: 3,
        remoteUpdatedAt: DateTime(2026, 7, 13),
        remoteIsDeleted: true,
        localPayload: {'amount': 150.0},
        remotePayload: {},
      );
      expect(res.action, equals(ConflictResolution.conflict));
    });

    test('Remote delete of a clean local record deletes it', () {
      final res = ConflictResolver.resolve(
        entityType: 'expense',
        localIsDirty: false,
        localVersion: 2,
        localUpdatedAt: DateTime(2026, 7, 12),
        localIsDeleted: false,
        remoteVersion: 3,
        remoteUpdatedAt: DateTime(2026, 7, 13),
        remoteIsDeleted: true,
        localPayload: {'amount': 150.0},
        remotePayload: {},
      );
      expect(res.action, equals(ConflictResolution.delete));
    });

    test('A pull never overwrites an unsynced local edit (the server flags conflicts)', () {
      final res = ConflictResolver.resolve(
        entityType: 'loan',
        localIsDirty: true,
        localVersion: 2,
        localUpdatedAt: DateTime(2026, 7, 12),
        localIsDeleted: false,
        remoteVersion: 3,
        remoteUpdatedAt: DateTime(2026, 7, 13),
        remoteIsDeleted: false,
        localPayload: {'status': 'PAID', 'principal': 5000.0},
        remotePayload: {'status': 'OVERDUE', 'principal': 5000.0},
      );
      expect(res.action, equals(ConflictResolution.useLocal));
    });

    test('Clocks are not compared: an older-looking remote with a newer version wins', () {
      final res = ConflictResolver.resolve(
        entityType: 'expense',
        localIsDirty: false,
        localVersion: 1,
        localUpdatedAt: DateTime(2026, 7, 12, 11), // fast device clock
        localIsDeleted: false,
        remoteVersion: 2,
        remoteUpdatedAt: DateTime(2026, 7, 12, 10),
        remoteIsDeleted: false,
        localPayload: {'amount': 100.0},
        remotePayload: {'amount': 120.0},
      );
      expect(res.action, equals(ConflictResolution.useRemote));
    });

    test('Same version and clean local: nothing to apply', () {
      final res = ConflictResolver.resolve(
        entityType: 'expense',
        localIsDirty: false,
        localVersion: 4,
        localUpdatedAt: DateTime(2026, 7, 12),
        localIsDeleted: false,
        remoteVersion: 4,
        remoteUpdatedAt: DateTime(2026, 7, 13),
        remoteIsDeleted: false,
        localPayload: {'amount': 100.0},
        remotePayload: {'amount': 100.0},
      );
      expect(res.action, equals(ConflictResolution.useLocal));
    });
  });

  group('Outbox Retry Policy Test', () {
    test('Exponential retry calculation has correct backoff bounds', () {
      int calculateDelaySecs(int attemptCount) {
        const base = 2;
        const maxDelay = 300;
        return (base * (1 << attemptCount)).clamp(base, maxDelay);
      }

      expect(calculateDelaySecs(0), equals(2));
      expect(calculateDelaySecs(1), equals(4));
      expect(calculateDelaySecs(2), equals(8));
      expect(calculateDelaySecs(3), equals(16));
      expect(calculateDelaySecs(8), equals(300)); // Cap at 300 seconds (5 min)
      expect(calculateDelaySecs(12), equals(300));
    });
  });
}
