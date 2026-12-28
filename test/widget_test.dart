import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';

import 'package:fiscora/core/sync/collections/conflict_record.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/auth/presentation/screens/conflict_resolution_screen.dart';

import 'core/sync/sync_test_fakes.dart';
import 'support/app_harness.dart';
import 'test_isar.dart';

void main() {
  late Directory dir;

  setUpAll(loadFonts);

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
      await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: ConflictResolutionScreen())));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();

    expect(find.text('Not synced'), findsOneWidget);
    expect(find.text('Transaction not synced'), findsOneWidget);
    expect(find.textContaining('Cafe e1'), findsOneWidget);
    expect(find.text('Account not found'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    expect(find.text('Everything is synced'), findsNothing);
  });

  testWidgets('the sync screen says all synced when nothing is stuck', (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: ConflictResolutionScreen())));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();

    expect(find.text('Everything is synced'), findsOneWidget);
  });

  testWidgets('CARD-50, MOB-24: a refused change and an account deleted elsewhere, on a real page', (tester) async {
    seedExpense('e1', amount: 450);
    final isar = IsarDatabase.instance.isar;
    isar.write((isar) {
      final op = isar.outboxOperations.where().findFirst()!
        ..outboxStatus = OutboxStatus.rejected.name
        ..lastError = 'Account not found';
      isar.outboxOperations.put(op);
      isar.conflictRecords.put(ConflictRecord()
        ..id = isar.conflictRecords.autoIncrement()
        ..entityType = 'account'
        ..clientId = 'sbi'
        ..localPayloadJson = '{"name":"SBI (xx4124)","currentBalance":5000,"type":"bank_account"}'
        ..serverPayloadJson = '{"__serverDeleted":true}'
        ..conflictAt = DateTime.utc(2026, 12, 28));
    });
    await tester.runAsync(() async {
      await pumpApp(tester, page: const ConflictResolutionScreen(), world: sample);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await frames(tester);
    expect(find.text('Transaction not synced'), findsOneWidget);
    expect(find.text('Account changed in two places'), findsOneWidget);
    expect(find.text('SBI (xx4124), ₹5,000, deleted on another device'), findsOneWidget);
    await saveShot(tester, 'sample sync_problems 360');

    await tester.tap(find.text('Account changed in two places'));
    await frames(tester);
    final restore = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Restore mine'));
    expect(restore.onPressed, isNotNull, reason: 'the balance set here can be kept');
    expect(find.text('Accept delete'), findsOneWidget);
    await saveShot(tester, 'sample sync_account_deleted 360');
    await closeApp(tester);
  });
}
