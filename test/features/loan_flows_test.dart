import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/features/loans/models/loan_model.dart';
import 'package:fiscora/features/loans/screens/add_loan_sheet.dart';
import 'package:fiscora/features/loans/screens/loan_sheet.dart';
import 'package:fiscora/features/loans/screens/record_repayment_sheet.dart';

import '../support/app_harness.dart';
import '../support/form_steps.dart';

Map<String, dynamic> _plain(Loan l) => l.toJson();

/// Loan sheet and forms, saving into memory.
void main() {
  setUpForms();
  Loan loan(String id) => sample.loans.firstWhere((l) => l.id == id);

  testWidgets('FORM-08: opening and saving a loan changes nothing', (t) async {
    final web = [
      ...sample.loans,
      Loan(id: 'agreed', type: 'given', name: 'Sita', principal: 10000, total: 11500, interestRate: 12, createdAt: day(2026, 1, 1)),
      Loan(id: 'simple', type: 'taken', name: 'Gold', principal: 10000, total: 10000, interestRate: 12, createdAt: day(2026, 1, 1)),
      Loan(
        id: 'noday',
        type: 'taken',
        name: 'No day',
        principal: 12000,
        total: 12000,
        createdAt: day(2026, 1, 1),
        isEmi: true,
        tenureMonths: 12,
        emiStartDate: DateTime(2026, 1, 31),
      ),
    ];
    for (final l in web) {
      final m = await openSheet(t, AddLoanSheet(loan: l));
      await tapText(t, 'Save changes');
      expect(m.loans.writes, 1, reason: l.id);
      expect(_plain(m.loans.rows[l.id]!), _plain(l), reason: l.id);
      await closeApp(t);
    }
  });

  testWidgets('a new loan: errors first, then one record however often Save is tapped', (t) async {
    final m = await openSheet(t, const AddLoanSheet());
    await tapText(t, 'Save');
    expect(find.text('Enter an amount, such as 50,000'), findsOneWidget);
    expect(find.text('Enter a name'), findsOneWidget);
    expect(m.loans.writes, 0);

    await t.enterText(amountField(), '50000');
    await t.enterText(fieldNamed('Person or lender'), 'Gold loan');
    await t.enterText(fieldNamed('Interest rate'), '12');
    await t.ensureVisible(find.text('Save'));
    await t.tap(find.text('Save'));
    await t.tap(find.text('Save'), warnIfMissed: false);
    await frames(t);
    expect(m.loans.writes, 1);
    final l = m.loans.rows.values.last;
    expect((l.type, l.principal, l.total, l.interestRate, l.isEmi), ('taken', 50000.0, 50000.0, 12.0, false));
    await closeApp(t);
  });

  testWidgets('an EMI that never ends is refused', (t) async {
    final m = await openSheet(t, AddLoanSheet(loan: loan('personal')));
    await t.enterText(fieldNamed('EMI'), '2000');
    await tapText(t, 'Save changes');
    expect(find.text('This EMI does not cover the interest. The loan would never end.'), findsOneWidget);
    expect(m.loans.writes, 0);
    await closeApp(t);
  });

  testWidgets('a repayment is added to the loan and to transactions once', (t) async {
    final m = await openSheet(t, RecordRepaymentSheet(loan: loan('amma')));
    await t.enterText(amountField(), '5000');
    await t.pump();
    expect(find.text('After this, ₹25,000 is left.'), findsOneWidget);
    await t.ensureVisible(find.text('Save'));
    await t.tap(find.text('Save'));
    await t.tap(find.text('Save'), warnIfMissed: false);
    await frames(t);
    expect(m.loans.rows['amma']!.outstanding, 25000);
    expect(m.loans.rows['amma']!.repayments, hasLength(2));
    expect(m.expenses.rows, hasLength(sample.txs.length + 1));
    final e = m.expenses.rows.values.last;
    expect((e.amount, e.merchant, e.accountId), (5000.0, 'Amma', 'hdfc'));
    await closeApp(t);
  });

  testWidgets('if only the transaction fails, trying again adds just that', (t) async {
    final m = await openSheet(t, RecordRepaymentSheet(loan: loan('ravi')));
    m.expenses.fail = true;
    await t.enterText(amountField(), '2500');
    await tapText(t, 'Save');
    expect(find.text("The repayment is saved, but it couldn't be added to your transactions."), findsOneWidget);
    expect(m.loans.rows['ravi']!.outstanding, 7500);
    m.expenses.fail = false;
    await tapText(t, 'Try again');
    expect(m.loans.writes, 1);
    expect(m.loans.rows['ravi']!.outstanding, 7500);
    // Money lent that comes back is money in.
    expect(m.expenses.rows.values.last.amount, -2500);
    expect(m.expenses.rows, hasLength(sample.txs.length + 1));
    await closeApp(t);
  });

  testWidgets('without the switch no transaction is added', (t) async {
    final m = await openSheet(t, RecordRepaymentSheet(loan: loan('amma')));
    await t.enterText(amountField(), '30000');
    await tapText(t, 'Also add it to transactions');
    expect(find.text('After this, nothing is left. The loan will be marked paid.'), findsOneWidget);
    await tapText(t, 'Save');
    expect(m.loans.rows['amma']!.isPaid, isTrue);
    expect(m.expenses.writes, 0);
    await closeApp(t);
  });

  testWidgets('Mark paid changes only the status; Delete asks first', (t) async {
    final m = await openSheet(t, LoanSheet(loan: loan('ravi')));
    await t.tap(find.byTooltip('More for Ravi'));
    await frames(t);
    await tapText(t, 'Mark paid');
    expect(_plain(m.loans.rows['ravi']!), {..._plain(loan('ravi')), 'status': 'paid'});
    await closeApp(t);

    final n = await openSheet(t, LoanSheet(loan: loan('ravi')));
    await t.tap(find.byTooltip('More for Ravi'));
    await frames(t);
    await tapText(t, 'Delete');
    expect(find.text('Delete Ravi?'), findsOneWidget);
    await tapText(t, 'Cancel');
    expect(n.loans.rows, contains('ravi'));
    await t.tap(find.byTooltip('More for Ravi'));
    await frames(t);
    await tapText(t, 'Delete');
    await t.tap(find.descendant(of: find.byType(Dialog), matching: find.text('Delete')));
    await frames(t);
    expect(n.loans.rows.containsKey('ravi'), isFalse);
    expect(n.loans.rows, hasLength(sample.loans.length - 1));
    await closeApp(t);
  });
}
