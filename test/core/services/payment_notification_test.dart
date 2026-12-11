import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/repositories/i_expense_repository.dart';
import 'package:fiscora/core/services/payment_notification_parser.dart';
import 'package:fiscora/core/services/sms_account_resolver.dart';
import 'package:fiscora/core/services/sms_import_service.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';

import 'sms_account_test.dart' show FakeAccounts, acc;

const gpay = 'com.google.android.apps.nbu.paisa.user';
const phonepe = 'com.phonepe.app';
final at = DateTime(2027, 1, 10, 13, 5);

ParsedSms? notif(String text, {String title = '', String pkg = phonepe, DateTime? when}) =>
    PaymentNotificationParser.parse(packageName: pkg, title: title, text: text, postedAt: when ?? at);

class FakeExpenses implements IExpenseRepository {
  final Map<String, Expense> rows = {};
  final Set<String> deleted = {};

  @override
  Future<Set<String>> getAllExpenseIds() async => {...rows.keys, ...deleted};
  @override
  Future<List<Expense>> findExpensesNear({
    required double amount,
    required DateTime date,
    Duration window = const Duration(minutes: 3),
  }) async =>
      rows.values
          .where((e) => (e.amount - amount).abs() < 0.001 && e.date.difference(date).abs() <= window)
          .toList();
  @override
  Future<Expense?> getActiveExpense(String id) async => deleted.contains(id) ? null : rows[id];
  @override
  Future<void> addExpense(Expense e) async => rows.putIfAbsent(e.id, () => e);
  @override
  Future<void> updateExpense(Expense e) async => rows[e.id] = e;
  @override
  Future<void> deleteExpense(String id) async => deleted.add(id);
  @override
  Future<CategorySelection?> getMerchantRule(String merchant) async => null;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  group('parsing UPI app notifications', () {
    test('debit: "Paid ₹120 to <payee>"', () {
      final t = notif('Paid ₹120 to Ramesh Stores')!;
      expect(t.amount, 120);
      expect(t.isDebit, isTrue);
      expect(t.merchant, 'Ramesh Stores');
      expect(t.origin, ParsedSms.originNotification);
      expect(t.sender, 'app:$phonepe');
    });

    test('debit to a UPI id keeps the handle name', () {
      final t = notif('You sent ₹50.00 to chaiwala@ybl', pkg: gpay)!;
      expect(t.amount, 50);
      expect(t.isDebit, isTrue);
      expect(t.merchant, 'Chaiwala');
    });

    test('credit: "Received ₹500 from <payer>"', () {
      final t = notif('Received ₹500 from Anita Sharma')!;
      expect(t.isDebit, isFalse);
      expect(t.merchant, 'Anita Sharma');
    });

    test('credit: chat-style title names the payer', () {
      final t = notif('Paid you ₹200', title: 'Ramesh Kumar', pkg: gpay)!;
      expect(t.isDebit, isFalse);
      expect(t.amount, 200);
      expect(t.merchant, 'Ramesh Kumar');
    });

    test('a generic title is not taken as the payee', () {
      expect(notif('₹75 paid', title: 'Payment successful')!.merchant, 'Unknown Merchant');
    });

    test('names the bank account when the app shows it', () {
      final t = notif('₹300 debited from HDFC Bank ••1234 to Swiggy')!;
      expect(t.bankName, 'HDFC Bank');
      expect(t.accountSnippet, 'xx1234');
    });

    for (final text in [
      'Ramesh requested ₹200 from you',
      'Your payment of ₹99 is pending',
      'Payment of ₹450 failed',
      'You won ₹10 cashback!',
      'Get ₹100 off on your next recharge',
      'Your electricity bill of ₹800 is due on 15 Jan',
      'AutoPay of ₹199 for Netflix will be debited tomorrow',
    ]) {
      test('ignores "$text"', () => expect(notif(text), isNull));
    }

    test('a refund for a failed payment is a credit', () {
      final t = notif('Refund of ₹450 for your failed payment has been credited')!;
      expect(t.isDebit, isFalse);
      expect(t.amount, 450);
    });

    test('ignores apps that are not on the list', () {
      expect(notif('Paid ₹120 to Ramesh', pkg: 'com.whatsapp'), isNull);
    });

    test('an app updating the same notification gives the same id', () {
      expect(notif('Paid ₹120 to Ramesh')!.dedupKey, notif('Paid ₹120 to Ramesh')!.dedupKey);
    });
  });

  group('importing notifications alongside bank SMS', () {
    late FakeExpenses expenses;
    late FakeAccounts accounts;
    late SmsImportService importer;

    setUp(() {
      expenses = FakeExpenses();
      accounts = FakeAccounts()..live['hdfc'] = acc('hdfc', 'HDFC Bank (xx1234)', institution: 'HDFC Bank');
      importer = SmsImportService(expenses, accounts);
    });

    ParsedSms sms(String body, DateTime when) =>
        SmsParserService.parseSmsBody(body, when, sender: 'VM-HDFCBK')!.withSource(sender: 'VM-HDFCBK', sentAtMs: when.millisecondsSinceEpoch);

    test('a small payment is saved from the notification, for review', () async {
      final saved = await importer.import(notif('Paid ₹120 to Ramesh Stores')!, note: 'n');
      expect(saved, isNotNull);
      expect(saved!.source, 'notification');
      expect(saved.amount, 120);
      expect(saved.needsReview, isTrue);
      expect(saved.accountId, SmsAccountResolver.unassignedId);
    });

    test('notification after the bank SMS for the same payment is skipped', () async {
      await importer.import(sms('Rs 800 debited from A/c XX1234 to VPA ramesh@ybl Ref 123456', at), note: 's');
      final dup = await importer.import(notif('Paid ₹800 to Ramesh', when: at.add(const Duration(seconds: 20)))!, note: 'n');
      expect(dup, isNull);
      expect(expenses.rows, hasLength(1));
    });

    test('bank SMS after the notification fills in the account instead of adding a row', () async {
      final first = await importer.import(notif('Paid ₹800 to Ramesh')!, note: 'n');
      final dup = await importer.import(
          sms('Rs 800 debited from A/c XX1234 to VPA ramesh@ybl Ref 123456', at.add(const Duration(minutes: 1))),
          note: 's');
      expect(dup, isNull);
      expect(expenses.rows, hasLength(1));
      expect(expenses.rows[first!.id]!.accountId, 'hdfc');
      expect(expenses.rows[first.id]!.merchant, 'Ramesh');
    });

    test('a deleted notification row is not brought back by the SMS', () async {
      final first = await importer.import(notif('Paid ₹800 to Ramesh')!, note: 'n');
      await expenses.deleteExpense(first!.id);
      await importer.import(sms('Rs 800 debited from A/c XX1234 to VPA ramesh@ybl Ref 123456', at), note: 's');
      expect(expenses.rows[first.id]!.accountId, SmsAccountResolver.unassignedId);
    });

    test('payments of the same amount far apart are both kept', () async {
      await importer.import(sms('Rs 800 debited from A/c XX1234 to VPA ramesh@ybl Ref 123456', at), note: 's');
      final later = await importer.import(notif('Paid ₹800 to Ramesh', when: at.add(const Duration(hours: 2)))!, note: 'n');
      expect(later, isNotNull);
      expect(expenses.rows, hasLength(2));
    });

    test('capture note names the app', () {
      expect(SmsImportService.captureNote(notif('Paid ₹120 to Ramesh', pkg: gpay)!), 'Auto-captured from Google Pay');
    });
  });
}
