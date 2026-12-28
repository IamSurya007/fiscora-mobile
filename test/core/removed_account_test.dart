import 'dart:io';

import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/services/sms_account_resolver.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_isar.dart';
import 'sync/sync_test_fakes.dart';

void main() {
  late Directory dir;
  final repo = IsarAccountRepository();
  Account sbi(String id) => Account(
      id: id, name: 'SBI (xx4124)', institution: 'SBI', type: AccountType.bank_account,
      currentBalance: 100, colorValue: 1, createdAt: DateTime.utc(2026));

  setUp(() async {
    dir = await openTestIsar();
    SyncEngine.instanceForTesting =
        SyncEngine.forTesting(FakeSyncApiClient()..onPush = (_, _) async => throw offline());
    await repo.addAccount(sbi('sms_acc_sbi_4124'));
    await repo.deleteAccount('sms_acc_sbi_4124');
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  test('a removed account refuses a balance or an edit instead of pretending to save', () async {
    await expectLater(repo.updateAccountBalance('sms_acc_sbi_4124', 5000), throwsStateError);
    await expectLater(repo.updateAccount(sbi('sms_acc_sbi_4124')), throwsStateError);
    expect(await repo.getAccounts(), isEmpty);
    expect(outbox().map((o) => o.operationType), isNot(contains('update')));
  });

  test('bank messages skip a removed account until it is added again', () async {
    final sms = SmsParserService.parseSmsBody(
        'Dear Customer, Rs.500.00 debited from your SBI A/c XX4124 on 28-12-26 to SWIGGY. -SBI', DateTime(2026, 12, 28), sender: 'VM-SBIINB')!;
    expect(SmsAccountResolver.idFor(sms.bankName, sms.accountSnippet), 'sms_acc_sbi_4124');
    expect(await SmsAccountResolver(repo).resolveAccountId(sms), isNull);
    await repo.addAccount(sbi('added-by-hand'));
    await repo.updateAccountBalance('added-by-hand', 5000);
    expect(await SmsAccountResolver(repo).resolveAccountId(sms), 'added-by-hand');
  });
}
