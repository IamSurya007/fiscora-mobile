import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_plus/isar_plus.dart';
import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/services/payment_notification_parser.dart';
import 'package:fiscora/core/services/sms_import_service.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/core/sync/isar_database.dart';
import 'package:fiscora/core/sync/outbox_operation.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/features/accounts/models/account_model.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/models/ledger_rules.dart';

import '../../test_isar.dart';
import '../sync/sync_test_fakes.dart';

/// SMS in, balances and totals out, on a real local database.
void main() {
  late Directory dir;
  final accounts = IsarAccountRepository();
  final expenses = IsarExpenseRepository();
  late SmsImportService importer;
  final day = DateTime(2026, 11, 14, 10);

  setUp(() async {
    dir = await openTestIsar();
    final engine = SyncEngine.forTesting(FakeSyncApiClient());
    SyncEngine.instanceForTesting = engine;
    engine.suspend(); // no background pushes during these tests
    importer = SmsImportService(expenses, accounts);
  });
  tearDown(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  ParsedSms sms(String body, DateTime at, {String sender = 'VM-HDFCBK'}) =>
      SmsParserService.parseSmsBody(body, at, sender: sender)!
          .withSource(sender: sender, sentAtMs: at.millisecondsSinceEpoch);
  Future<Expense?> add(String body, DateTime at, {String sender = 'VM-HDFCBK'}) =>
      importer.import(sms(body, at, sender: sender), note: 'Imported from SMS');
  Future<Account> only() async => (await accounts.getAccounts()).single;
  Future<List<Expense>> rows() => expenses.watchExpenses().first;

  test('a new account with no known balance stays "unknown" instead of going negative', () async {
    await add('Rs 500 debited from A/c XX1234 at SWIGGY', day);
    await add('Rs 900 debited from A/c XX1234 at ZOMATO', day.add(const Duration(days: 1)));
    final a = await only();
    expect(a.currentBalance, 0);
    expect(a.isBalanceUnknown, isTrue);
  });

  test('the balance in the SMS is what the account shows', () async {
    await add('Rs 500 debited from A/c XX1234 at SWIGGY. Avl Bal Rs 9,500.00', day);
    expect((await only()).currentBalance, 9500);
    // No balance in this one: subtract it.
    await add('Rs 300 debited from A/c XX1234 at ZOMATO', day.add(const Duration(hours: 1)));
    expect((await only()).currentBalance, 9200);
    // Cash was withdrawn without an SMS in between: the bank's figure wins.
    await add('Rs 200 debited from A/c XX1234 at UBER. Avl Bal Rs 7,000.00', day.add(const Duration(hours: 2)));
    expect((await only()).currentBalance, 7000);
  });

  test('importing old SMS after setting the balance does not move it', () async {
    await accounts.addAccount(Account(
      id: 'mine', name: 'HDFC Bank (xx1234)', institution: 'HDFC Bank', type: AccountType.bank_account,
      currentBalance: 20000, colorValue: 0, createdAt: DateTime.now(),
    ));
    await add('Rs 500 debited from A/c XX1234 at SWIGGY. Avl Bal Rs 9,500.00', day);
    await add('Rs 800 credited to A/c XX1234 from RAVI', day);
    expect((await only()).currentBalance, 20000);
    expect(await rows(), hasLength(2));
    // A payment after that does.
    await add('Rs 1,000 debited from A/c XX1234 at DMART', DateTime.now().add(const Duration(minutes: 1)));
    expect((await only()).currentBalance, 19000);
  });

  test('a scan repairs a balance that drifted, from the newest SMS that states one', () async {
    await accounts.addAccount(Account(
      id: 'sms_acc_hdfc_1234', name: 'HDFC Bank (xx1234)', institution: 'HDFC Bank', type: AccountType.bank_account,
      currentBalance: 0, openingBalance: -45000, colorValue: 0, createdAt: day,
    ));
    await importer.reconcileBalances([
      sms('Rs 200 debited from A/c XX1234 at UBER. Avl Bal Rs 7,000.00', day.add(const Duration(days: 1))),
      sms('Rs 500 debited from A/c XX1234 at SWIGGY. Avl Bal Rs 9,500.00', day),
    ]);
    expect((await only()).currentBalance, 7000);
  });

  test('a card limit is never taken for a balance', () async {
    await add('INR 2,450.00 spent using ICICI Bank Card XX9003 on 14-Nov-26 on MYNTRA. Avl Limit: INR 97,550.00.', day,
        sender: 'VM-ICICIB');
    final card = await only();
    expect(card.isCreditCard, isTrue);
    expect(card.currentBalance, 2450);
  });

  test('money moved between own accounts is one transfer, not spend plus income', () async {
    await add('Rs 5,000 debited from A/c XX1234 to SELF. UPI Ref 612345678901', day);
    await add('Rs 5,000 credited to A/c XX777 from SURYA. UPI Ref 612345678901', day.add(const Duration(seconds: 40)),
        sender: 'VM-AXISBK');
    final all = await rows();
    expect(all, hasLength(1));
    expect(all.single.isTransfer, isTrue);
    expect(all.single.countsAsSpend, isFalse);
    expect(all.single.transferAccountId, contains('777'));

    // Scanning the inbox again finds neither message new.
    final again = await importer.filterNew([
      sms('Rs 5,000 debited from A/c XX1234 to SELF. UPI Ref 612345678901', day),
      sms('Rs 5,000 credited to A/c XX777 from SURYA. UPI Ref 612345678901', day.add(const Duration(seconds: 40)),
          sender: 'VM-AXISBK'),
    ]);
    expect(again, isEmpty);
  });

  test('the same transfer with the credit arriving first', () async {
    await add('Rs 5,000 credited to A/c XX777 from SURYA. UPI Ref 612345678901', day, sender: 'VM-AXISBK');
    await add('Rs 5,000 debited from A/c XX1234 to SELF. UPI Ref 612345678901', day.add(const Duration(minutes: 1)));
    final t = (await rows()).single;
    expect(t.amount, 5000);
    expect(t.accountId, contains('1234'));
    expect(t.transferAccountId, contains('777'));
  });

  test('two messages for one payment are one transaction', () async {
    await add('Rs 250 debited from A/c XX1234 to RAVI. UPI Ref 612345678902', day);
    await add('Sent Rs.250.00 From HDFC Bank A/C *1234 To RAVI On 14/11 Ref 612345678902', day.add(const Duration(minutes: 20)));
    expect(await rows(), hasLength(1));
  });

  test('a payment that was reversed is neither spend nor income', () async {
    await add('Rs 640 debited from A/c XX1234 to IRCTC. UPI Ref 612345678903', day);
    await add('Rs 640 for UPI Ref 612345678903 has been reversed to A/c XX1234', day.add(const Duration(hours: 3)));
    final all = await rows();
    expect(all, hasLength(2));
    expect(all.where((e) => e.countsAsSpend || e.countsAsIncome), isEmpty);
  });

  test('an SMS and an app notification handled at the same moment give one row', () async {
    final notification = PaymentNotificationParser.parse(
        packageName: 'com.phonepe.app', title: '', text: 'Paid ₹800 to Ramesh', postedAt: day)!;
    await Future.wait([
      importer.import(notification, note: 'n'),
      add('Rs 800 debited from A/c XX1234 to VPA ramesh@ybl. UPI Ref 612345678904. Avl Bal Rs 4,200', day.add(const Duration(seconds: 3))),
    ]);
    final row = (await rows()).single;
    expect(row.accountId, contains('1234'));
    final byId = {for (final a in await accounts.getAccounts()) a.id: a.currentBalance};
    expect(byId[row.accountId], 4200);
    expect(byId['default_bank'], 0);
  });

  test('balance corrections reuse the account update already waiting to sync', () async {
    for (var i = 0; i < 5; i++) {
      await add('Rs 10$i debited from A/c XX1234 at SHOP$i STORE. Avl Bal Rs ${9000 - i}', day.add(Duration(hours: i)));
    }
    final ops = IsarDatabase.instance.isar.outboxOperations.where().findAll().where((o) => o.entityType == 'account');
    expect(ops, hasLength(1));
    expect((await only()).currentBalance, 8996);
  });
}
