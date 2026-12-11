import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';

import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/auth/presentation/screens/conflict_resolution_screen.dart';

import 'core/sync/sync_test_fakes.dart';
import 'test_isar.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await openTestIsar();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(FakeSyncApiClient());
  });

  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  testWidgets('the sync screen lists a rejected change with its reason, retry and discard', (tester) async {
    seedExpense('e1', amount: 450);
    final isar = IsarDatabase.instance.isar;
    isar.write((isar) {
      final op = isar.outboxOperations.where().findFirst()!
        ..outboxStatus = OutboxStatus.rejected.name
        ..lastError = 'Account not found';
      isar.outboxOperations.put(op);
    });

    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: ConflictResolutionScreen()));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();

    expect(find.text('Not synced'), findsOneWidget);
    expect(find.text('Transaction not synced'), findsOneWidget);
    expect(find.textContaining('Cafe e1'), findsOneWidget);
    expect(find.text('Account not found'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    expect(find.text('All Synced Up!'), findsNothing);
  });

  testWidgets('the sync screen says all synced when nothing is stuck', (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(const MaterialApp(home: ConflictResolutionScreen()));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();

    expect(find.text('All Synced Up!'), findsOneWidget);
  });
}
