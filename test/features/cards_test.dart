import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/constants/app_colors.dart';
import 'package:fiscora/core/services/amount_privacy.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/section_card.dart';
import 'package:fiscora/features/budget/budget_summary.dart';
import 'package:fiscora/features/budget/widgets/budget_category_sheet.dart';
import 'package:fiscora/features/budget/widgets/budget_line_row.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/screens/expenses_screen.dart';
import 'package:fiscora/features/expenses/widgets/transaction_sheet.dart';
import 'package:fiscora/features/investments/investment_facts.dart';
import 'package:fiscora/features/investments/models/investment_model.dart';
import 'package:fiscora/features/investments/screens/investment_card.dart';
import 'package:fiscora/features/investments/screens/investment_sheet.dart';
import 'package:fiscora/features/loans/models/loan_model.dart';
import 'package:fiscora/features/loans/screens/loan_card.dart';
import 'package:fiscora/features/loans/screens/loan_sheet.dart';
import 'package:fiscora/features/loans/screens/record_repayment_sheet.dart';

import '../support/app_harness.dart';
import '../support/form_steps.dart';

const money = Money(false);

/// The CARD checks of design/CARDS.md, on 28 Dec 2026, 10:00 in India.
void main() {
  setUpForms();

  Loan loan({
    String type = 'taken',
    double principal = 10000,
    double? total,
    double rate = 0,
    DateTime? due,
    double paid = 0,
    DateTime? since,
    String status = 'active',
  }) =>
      Loan(
        id: 'l',
        type: type,
        name: 'Ravi',
        principal: principal,
        total: total ?? principal,
        interestRate: rate,
        createdAt: since ?? day(2026, 6, 1),
        repaymentDate: due,
        status: status,
        repayments: [if (paid > 0) LoanRepayment(id: 'p', date: DateTime(2026, 9, 1), amount: paid)],
      );

  Investment inv(
    String type, {
    double monthly = 0,
    double principal = 60000,
    double? maturity,
    double? value,
    int months = 24,
    DateTime? start,
    DateTime? end,
  }) =>
      Investment(
        id: 'i',
        type: type,
        name: 'Plan',
        monthlyAmount: monthly,
        principal: principal,
        maturityAmount: maturity ?? principal,
        currentValue: value,
        durationMonths: months,
        startDate: start ?? day(2026, 1, 5),
        maturityDate: end ?? day(2028, 1, 5),
        institution: '',
      );

  Future<void> show(WidgetTester t, Widget card, {World? world}) => pumpApp(
        t,
        page: Scaffold(body: ListView(children: [card])),
        world: world ?? sample,
        device: usual,
      );

  group('Loans', () {
    final car = sample.loans.firstWhere((l) => l.id == 'car');
    final personal = sample.loans.firstWhere((l) => l.id == 'personal');

    test('CARD-20: the car loan', () {
      expect(money(car.outstanding), '₹5,74,448.11');
      expect(money(car.totalPaid), '₹2,87,240');
      expect(money(car.totalPayable), '₹8,61,688.11');
      expect(car.caption, '20 of 60 EMIs paid');
      expect(car.nextStep(money), (text: 'Overdue by 2 days', detail: 'EMI ₹14,362', urgent: true));
      expect(car.schedule.last.dueDate, DateTime(2030, 3, 26));
    });

    testWidgets('CARD-20, MOB-21: its card says so once, in red', (t) async {
      await show(t, LoanCard(loan: car));
      for (final text in ['₹5,74,448.11', '₹2,87,240 paid', 'of ₹8,61,688.11', '20 of 60 EMIs paid', 'EMI ₹14,362']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      final late = t.widget<Text>(find.text('Overdue by 2 days'));
      expect(late.style!.color, AppColors.expenseRed);
      await closeApp(t);
    });

    test('CARD-21: the personal loan with three late', () {
      expect(personal.nextStep(money), (text: '3 EMIs due since 5 Oct', detail: '₹28,809 in all', urgent: true));
      expect(personal.repaidFraction, 0);
    });

    test('CARD-22: the button shows for 0 and 7 days, not 8 or no date', () {
      bool at(int days) => loan(due: testNow.add(Duration(days: days))).showsRecord;
      expect([at(-1), at(0), at(7), at(8)], [true, true, true, false]);
      expect(loan().showsRecord, isFalse);
      expect(loan().nextStep(money).text, 'No due date');
      expect(loan(due: testNow).nextStep(money).text, 'Due today');
      expect(loan(due: testNow).nextStep(money).urgent, isFalse, reason: 'not late on the day itself');
    });

    test('CARD-23: never below 0, and long loans have a schedule', () {
      expect(loan(paid: 12000).outstanding, 0);
      expect(loan(paid: 12000).repaidFraction, 1);
      final long = Loan(
        id: 'x',
        type: 'taken',
        name: 'x',
        principal: 6000000,
        total: 6000000,
        createdAt: testNow,
        isEmi: true,
        tenureMonths: 600,
        emiStartDate: DateTime(2027, 1, 31),
      );
      expect(long.schedule, hasLength(600));
      expect(long.outstanding, 6000000);
    });

    test('CARD-24 (C3): a typed total wins, otherwise simple interest for each full day', () {
      expect(loan(total: 12000).outstanding, 12000);
      expect(loan(total: 12000, rate: 12).outstanding, 12000);
      expect(loan(total: 0).outstanding, 10000);
      expect(loan(rate: 12, since: day(2025, 12, 28)).outstanding, 11200);
      expect(loan(rate: 12, since: testNow).outstanding, 10000);
      expect(loan(rate: 12, since: day(2025, 12, 28), status: 'paid').currentTotal, 10000);
    });

    test('CARD-25: money lent', () {
      final lent = loan(type: 'given', due: day(2026, 12, 20), paid: 2000);
      expect(lent.recordLabel, 'Record money received');
      expect(lent.paidWord, 'received');
      expect(lent.nextStep(money), (text: 'Overdue by 8 days', detail: null, urgent: true));
    });

    test('C8, FORM-15: a part payment is taken off the suggestion', () {
      Loan paid(double v) => personal.copyWith(repayments: [LoanRepayment(id: 'a', date: DateTime(2026, 10, 5), amount: v)]);
      expect(personal.suggestedRepayment, 9603);
      expect(paid(4801.5).suggestedRepayment, 4801.5);
      expect(paid(9603).suggestedRepayment, 9603);
    });

    testWidgets('FORM-15: chips for three late; more than is left warns and marks it paid', (t) async {
      await openSheet(t, RecordRepaymentSheet(loan: personal));
      await tapText(t, 'All 3 due');
      expect(t.widget<TextField>(amountField()).controller!.text, '28,809');
      await closeApp(t);

      final m = await openSheet(t, RecordRepaymentSheet(loan: sample.loans.firstWhere((l) => l.id == 'amma')));
      await t.enterText(amountField(), '30500');
      await t.pump();
      expect(find.text('This is ₹500 more than what is left. The loan will be marked paid.'), findsOneWidget);
      await tapText(t, 'Save');
      expect(m.loans.rows['amma']!.isPaid, isTrue);
      await closeApp(t);
    });

    testWidgets("CARD-04: the card's button does not open the card", (t) async {
      await show(t, LoanCard(loan: car));
      await t.tap(find.text('Record repayment'));
      await frames(t);
      expect(find.byType(RecordRepaymentSheet), findsOneWidget);
      expect(find.byType(LoanSheet), findsNothing);
      await closeApp(t);
    });

    testWidgets('CARD-05: one sentence, then the button', (t) async {
      final handle = t.ensureSemantics();
      await show(t, LoanCard(loan: car));
      expect(
        find.bySemanticsLabel(RegExp(r'^HDFC car loan, you owe ₹5,74,448\.11, 20 of 60 EMIs paid, .*EMI ₹14,362, overdue by 2 days$')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Record repayment'), findsOneWidget);
      handle.dispose();
      await closeApp(t);
    });
  });

  group('Investments', () {
    final sip = sample.investments.firstWhere((i) => i.id == 'sip');

    test('CARD-30: a SIP with a value', () {
      expect(sip.progressText, 'Month 21 of 120');
      expect(sip.expectedPaidIn, 210000);
      expect(sip.headline, (amount: 226400.0, word: 'current value'));
    });

    testWidgets('CARD-30: its sheet never calls the whole plan invested', (t) async {
      await pumpApp(t, sheet: (_) => InvestmentSheet(investment: sip), world: sample);
      expect(find.text('Put in, if no month was missed'), findsOneWidget);
      expect(find.text('₹2,10,000'), findsOneWidget);
      expect(find.textContaining('12,00,000'), findsNothing);
      expect(find.textContaining('Invested'), findsNothing);
      expect(
        find.text('Estimate at the end: ₹23,23,391, if it grew 12% every year. Real returns go up and down.'),
        findsOneWidget,
      );
      await closeApp(t);
    });

    testWidgets('CARD-31, FORM-18: without a value or a rate there is no estimate', (t) async {
      final plain = inv('SIP', monthly: 5000, principal: 120000);
      expect(plain.headline, (amount: 5000.0, word: 'a month'));
      expect(plain.estimateRate, isNull);
      await show(t, InvestmentCard(investment: plain));
      expect(find.text('Add value'), findsOneWidget);
      expect(find.text('No current value yet'), findsOneWidget);
      await closeApp(t);
      await pumpApp(t, sheet: (_) => InvestmentSheet(investment: plain), world: sample);
      expect(find.textContaining('Estimate'), findsNothing);
      await closeApp(t);
    });

    test('CARD-32: the case follows the monthly amount, not the type', () {
      expect(inv('FD', maturity: 70000).layout, InvestmentCase.deposit);
      expect(inv('PPF', maturity: 70000).sideText(money), '₹70,000 at maturity');
      expect(inv('OTHER').sideText(money), 'No maturity amount');
      expect(inv('FD', maturity: 0).sideText(money), 'No maturity amount');
      expect(inv('RD', monthly: 1000).layout, InvestmentCase.recurringDeposit);
      expect(inv('MF', monthly: 1000).layout, InvestmentCase.plan);
      expect(inv('MF', value: 1).layout, InvestmentCase.oneTimeValue);
      expect(inv('MF').headline, (amount: 60000.0, word: 'put in'));
    });

    test('CARD-33: tomorrow, today and yesterday', () {
      Investment ends(int d) => inv('FD', maturity: 70000, end: day(2026, 12, d));
      expect(ends(29).progressText, 'Matures in 1 day');
      expect(ends(28).isMatured, isTrue);
      expect(ends(28).endText, startsWith('Matured on 28 Dec.'));
      expect(ends(27).endText, startsWith('Matured on 27 Dec.'));
      expect(ends(27).headline, (amount: 70000.0, word: 'at maturity'));
      // An estimate is never shown as if it arrived.
      final fund = inv('SIP', monthly: 1000, maturity: 99999, end: day(2026, 12, 3));
      expect(fund.headline, (amount: 1000.0, word: 'a month'));
      expect(fund.endText, 'Ended on 3 Dec.');
    });

    test('CARD-34: up, down and the same', () {
      expect(inv('MF', value: 71500).change(money), 'Up ₹11,500 on ₹60,000');
      expect(inv('MF', value: 48500).change(money), 'Down ₹11,500 on ₹60,000');
      expect(inv('MF', value: 60000).change(money), 'Same as you put in');
    });

    test('CARD-35: started on the 31st, February counts on its last day', () {
      final rd = inv('RD', monthly: 1000, start: day(2026, 1, 31));
      clockForTesting = () => day(2026, 2, 27);
      expect(rd.monthsSoFar, 1);
      clockForTesting = () => day(2026, 2, 28);
      expect(rd.monthsSoFar, 2);
    });
  });

  group('Budgets', () {
    BudgetLine line(double spent, double limit) => BudgetLine(categoryId: 'food', spent: spent, limit: limit);

    testWidgets('CARD-40: the words at each level', (t) async {
      for (final (spent, limit, amount, word) in [
        (7990.0, 10000.0, '₹2,010', 'left'),
        (8000.0, 10000.0, '₹2,000', 'nearly used'),
        (10000.0, 10000.0, '₹0', 'used up'),
        (10000.01, 10000.0, '₹0.01', 'over'),
        (1800.0, 0.0, '₹1,800', 'spent'),
      ]) {
        await show(t, BudgetLineRow(line: line(spent, limit), onTap: () {}));
        expect(find.text(amount), findsOneWidget, reason: '$spent of $limit');
        expect(find.text(word), findsOneWidget, reason: '$spent of $limit');
        expect(find.text('No limit'), limit == 0 ? findsOneWidget : findsNothing);
        expect(find.byType(ShareBar), limit == 0 ? findsNothing : findsOneWidget);
        await closeApp(t);
      }
    });

    World spending(List<(String, double, double)> lines, {DateTime? on}) => World(
          accounts: sample.accounts,
          txs: [for (final (i, l) in lines.indexed) if (l.$2 > 0) tx('b$i', l.$2, 'M$i', l.$1, on: on)],
          budget: {for (final l in lines) l.$1: {'limit': l.$3}},
        );
    final design = spending([
      ('groceries', 12400, 15000),
      ('housing', 32000, 35000),
      ('food', 4320, 10000),
      ('shopping', 8650, 18000),
      ('health', 1800, 0),
    ]);

    testWidgets('CARD-41, CARD-43 (C6): a category without a limit does not lower what is left', (t) async {
      final s = BudgetSummary.of(design.txs, design.budget, DateTime(2026, 12));
      expect((s.limit, s.spent, s.left), (78000.0, 57370.0, 20630.0));
      await pumpApp(t, page: const ExpensesScreen(initialTab: 0), world: design);
      for (final text in ['₹20,630', '₹57,370 of ₹78,000', 'About ₹5,157 a day for 4 days.', 'Day 28 of 31']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await closeApp(t);
    });

    test('CARD-42: the first, the last and midnight in India', () {
      final december = DateTime(2026, 12);
      clockForTesting = () => DateTime.utc(2026, 11, 30, 18, 29); // 23:59 on 30 Nov
      expect(monthProgress(december), isNull);
      clockForTesting = () => DateTime.utc(2026, 11, 30, 18, 31); // 00:01 on 1 Dec
      expect(monthProgress(december), (day: 1, days: 31, left: 31));
      clockForTesting = () => day(2026, 12, 31);
      expect(monthProgress(december), (day: 31, days: 31, left: 1));
      clockForTesting = () => day(2028, 2, 29);
      expect(monthProgress(DateTime(2028, 2)), (day: 29, days: 29, left: 1));
    });

    testWidgets('CARD-44: a past month has no day count or daily amount', (t) async {
      final past = spending([('food', 4000, 10000)], on: day(2026, 11, 10));
      await pumpApp(t, page: const ExpensesScreen(initialTab: 0), world: past);
      await t.tap(find.byTooltip('Previous month'));
      await frames(t);
      expect(find.text('Left over'), findsOneWidget);
      expect(find.textContaining('Day '), findsNothing);
      expect(find.textContaining('a day'), findsNothing);
      await closeApp(t);
    });

    testWidgets('CARD-46: the lines of a category add up', (t) async {
      final subs = ['groceries', 'eating_out', 'coffee', 'delivery', 'snacks', 'alcohol', 'other'];
      final world = World(
        accounts: sample.accounts,
        budget: {'food': {'limit': 20000}},
        txs: [
          for (final (i, s) in subs.indexed) tx('s$i', 100.0 * (i + 1), 'S', 'food', sub: 'food.$s'),
          tx('split', 1000, 'DMart', 'food', splits: const [
            SplitLine(categoryId: 'food', subcategoryId: '', amount: 600),
            SplitLine(categoryId: 'shopping', subcategoryId: '', amount: 400),
          ]),
          tx('spread', 1200, 'Club', 'food', spread: 12),
        ],
      );
      final l = BudgetSummary.of(world.txs, world.budget, DateTime(2026, 12)).lines.single;
      expect(l.spent, 2800 + 600 + 100);
      expect(l.rest, 700);
      expect(l.parts.fold(0.0, (s, p) => s + p.$2) + l.rest, l.spent);
      await pumpApp(t, sheet: (_) => BudgetCategorySheet(categoryId: 'food', month: DateTime(2026, 12)), world: world);
      // 700, 600, 500, 400 and 300 have their own line; 200 and 100 do not.
      expect(find.text('Everything else'), findsOneWidget);
      expect(find.text('Split or spread payments'), findsOneWidget);
      await closeApp(t);
    });
  });

  group('Transactions', () {
    testWidgets('CARD-10: only the first tag shows in the row', (t) async {
      final e = tx('m', 500, 'Shop', 'food', review: true, scope: 'business', spread: 12);
      final world = World(accounts: sample.accounts, txs: [e]);
      await pumpApp(t, page: const ExpensesScreen(initialTab: 1), world: world);
      expect(find.text('To review'), findsOneWidget);
      expect(find.text('Business'), findsNothing);
      expect(find.text('Over 12 months'), findsNothing);
      await closeApp(t);
    });

    testWidgets('CARD-13: a transfer has neither chips nor a switch', (t) async {
      await pumpApp(t, sheet: (_) => TransactionSheet(expense: sample.txs[3]), world: sample);
      expect(find.text('Moved between your own accounts, so it is not spending.'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      expect(find.text('More'), findsNothing);
      await closeApp(t);

      await pumpApp(t, sheet: (_) => TransactionSheet(expense: sample.txs[4]), world: sample);
      expect(find.text('Count as income'), findsOneWidget);
      await closeApp(t);
    });

    testWidgets('CARD-14: payments at the merchant this month', (t) async {
      Future<void> at(List<Expense> txs) async {
        await pumpApp(
          t,
          sheet: (_) => TransactionSheet(expense: txs.first),
          world: World(accounts: sample.accounts, txs: txs),
        );
      }

      final november = tx('n', 900, 'BigBasket', 'groceries', on: day(2026, 11, 30));
      final one = tx('a', 1000, 'BigBasket', 'groceries');
      await at([one, november]);
      expect(find.textContaining('this month'), findsNothing);
      await closeApp(t);
      await at([one, tx('b', 500, 'BIGBASKET', 'groceries', days: 3), november]);
      expect(find.text('At BigBasket this month'), findsOneWidget);
      expect(find.textContaining('2 payments, ₹1,500'), findsOneWidget);
      await closeApp(t);
    });
  });
}
