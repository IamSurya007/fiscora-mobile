import 'package:fiscora/core/services/sms_dedup.dart';
import 'package:fiscora/core/services/sms_import_service.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payment_notification_test.dart' show FakeExpenses;
import 'sms_account_test.dart' show FakeAccounts;

final at = DateTime(2026, 9, 14, 13, 5, 22, 345);

ParsedSms sms({String merchant = 'Swiggy', DateTime? date, int? sentAtMs, double amount = 250}) => ParsedSms(
      amount: amount,
      merchant: merchant,
      account: 'HDFC Bank (xx1234)',
      isDebit: true,
      date: date ?? at,
      body: 'Rs.$amount debited to SWIGGY',
      sender: 'VM-HDFCBK',
      sentAtMs: sentAtMs ?? at.millisecondsSinceEpoch - 4000,
    );

Expense saved({String? id, String merchant = 'SWIGGY', DateTime? date, String source = 'sms'}) => Expense(
      id: id ?? SmsDedup.legacyKey(dateMs: at.millisecondsSinceEpoch, amount: 250, merchant: 'SWIGGY'),
      amount: 250,
      category: '',
      note: '',
      date: date ?? at,
      method: 'upi',
      source: source,
      merchant: merchant,
      accountId: 'a',
      createdAt: at,
    );

/// Whether the scan drops [txn], offers it unticked, or offers it ticked.
Future<String> offer(Expense row, ParsedSms txn) async {
  final importer = SmsImportService(FakeExpenses()..rows[row.id] = row, FakeAccounts());
  final fresh = await importer.filterNew([txn]);
  if (fresh.isEmpty) return 'dropped';
  return (await importer.possibleDuplicates(fresh)).contains(txn.dedupKey) ? 'unticked' : 'ticked';
}

void main() {
  test('an untouched row from an old build is dropped', () async {
    expect(await offer(saved(), sms()), 'dropped');
  });
  test('an old row the user renamed is not ticked again', () async {
    expect(await offer(saved(merchant: 'Lunch'), sms(merchant: 'Swiggy Ltd')), 'unticked');
    expect(await offer(saved(merchant: 'Lunch'), sms(date: at.add(const Duration(seconds: 1)))), 'unticked');
  });
  test('a message copied to a new phone without its sent time is not ticked again', () async {
    expect(await offer(saved(id: sms().dedupKey), sms(sentAtMs: at.millisecondsSinceEpoch)), 'unticked');
  });
  test('an old automatic row saved as manual, hours off, is not ticked again', () async {
    final early = at.subtract(const Duration(hours: 5, minutes: 30));
    expect(await offer(saved(source: 'manual', date: early), sms()), 'unticked');
  });
  test('separate payments stay ticked', () async {
    expect(await offer(saved(), sms(amount: 40)), 'ticked');
    expect(await offer(saved(id: 'other', date: at.subtract(const Duration(hours: 2))), sms()), 'ticked');
  });
}
