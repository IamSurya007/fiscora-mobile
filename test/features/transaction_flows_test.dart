import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/app_controls.dart';
import 'package:fiscora/core/widgets/app_fields.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/expenses/models/expense_model.dart';
import 'package:fiscora/features/expenses/screens/add_expense_sheet.dart';
import 'package:fiscora/features/expenses/screens/expenses_screen.dart';
import 'package:fiscora/features/expenses/widgets/transaction_sheet.dart';

import '../support/app_harness.dart';
import '../support/memory_repos.dart';

/// The transaction sheet and form, saving into memory.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    mockChannels();
  });
  setUp(() => clockForTesting = () => testNow);
  tearDown(() => clockForTesting = DateTime.now);

  Future<Memory> open(WidgetTester t, Widget Function(Memory m) sheet, {World? world, bool hidden = false}) async {
    final m = Memory(world ?? sample);
    await pumpApp(t, sheet: (_) => sheet(m), world: world ?? sample, records: m.overrides, hidden: hidden, device: usual);
    return m;
  }

  Future<void> tap(WidgetTester t, String text) async {
    final f = find.text(text).last;
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await frames(t);
  }

  Finder amount() => find.descendant(of: find.byType(AmountField), matching: find.byType(TextField));
  Finder field(String label) =>
      find.descendant(of: find.widgetWithText(AppTextField, label), matching: find.byType(TextField));

  group('Changing the category', () {
    testWidgets('CARD-11: one tap saves it with a rule, Undo brings all of it back', (t) async {
      final m = await open(t, (m) => TransactionSheet(expense: sample.txs[0]));
      const before = CategorySelection('health', '');
      m.expenses.rules['bigbasket'] = before;

      await tap(t, 'Food & Drinks');
      expect(m.expenses.rows['t1']!.categoryId, 'food');
      expect(m.expenses.rows['t1']!.needsReview, isFalse);
      expect(m.expenses.rules['bigbasket']!.categoryId, 'food');
      expect(find.text('Moved to Food & Drinks. New payments at BigBasket will go there too.'), findsOneWidget);

      await tap(t, 'Undo');
      expect(m.expenses.rows['t1']!.categoryId, 'groceries');
      expect(m.expenses.rows['t1']!.needsReview, isTrue);
      expect(m.expenses.rules['bigbasket'], before, reason: 'the rule from before, not none');
      await closeApp(t);
    });

    testWidgets('CARD-12: asks about the others at that merchant, and moves only those', (t) async {
      final m = await open(t, (m) => TransactionSheet(expense: sample.txs[0]));
      await tap(t, 'Food & Drinks');
      // Three this month and one in November.
      expect(find.text('Move your 4 other BigBasket payments too?'), findsOneWidget);
      await tap(t, 'Move all');
      for (final id in ['t1', 't7', 't8', 't9', 't12']) {
        expect(m.expenses.rows[id]!.categoryId, 'food', reason: id);
      }
      expect(m.expenses.rows['t3']!.categoryId, 'groceries', reason: 'another merchant');

      await tap(t, 'Undo');
      for (final id in ['t1', 't7', 't8', 't9', 't12']) {
        expect(m.expenses.rows[id]!.categoryId, 'groceries', reason: id);
      }
      expect(m.expenses.rules, isEmpty, reason: 'there was no rule before');
      await closeApp(t);
    });

    testWidgets('CARD-12: does not ask when there are no others, and makes no rule without a merchant', (t) async {
      final m = await open(t, (m) => TransactionSheet(expense: sample.txs[1]));
      await tap(t, 'Groceries');
      expect(find.textContaining('too?'), findsNothing);
      await closeApp(t);

      final world = World(accounts: sample.accounts, txs: [tx('n', 100, '', 'food'), ...sample.txs]);
      final n = await open(t, (m) => TransactionSheet(expense: world.txs[0]), world: world);
      await tap(t, 'Groceries');
      expect(n.expenses.rows['n']!.categoryId, 'groceries');
      expect(n.expenses.rules, isEmpty);
      expect(find.text('Moved to Groceries.'), findsOneWidget);
      expect(m.expenses.rules['third wave coffee']!.categoryId, 'groceries');
      await closeApp(t);
    });

    testWidgets('CARD-11: Undo still works from the message after the sheet is closed', (t) async {
      final m = Memory(sample);
      await pumpApp(t, page: const ExpensesScreen(initialTab: 1), world: sample, records: m.overrides);
      await t.tap(find.text('Third Wave Coffee'));
      await frames(t);
      await tap(t, 'Groceries');
      expect(m.expenses.rows['t2']!.categoryId, 'groceries');
      await t.tap(find.byTooltip('Close'));
      await frames(t);
      expect(find.byType(TransactionSheet), findsNothing);
      await tap(t, 'Undo');
      expect(m.expenses.rows['t2']!.categoryId, 'food');
      expect(m.expenses.rules, isEmpty);
      await closeApp(t);
    });

    testWidgets('a failed change says so and changes nothing', (t) async {
      final m = await open(t, (m) => TransactionSheet(expense: sample.txs[0]));
      m.expenses.fail = true;
      await tap(t, 'Food & Drinks');
      expect(find.text("Couldn't save that. Try again."), findsOneWidget);
      expect(m.expenses.rows['t1']!.categoryId, 'groceries');
      expect(find.text('Undo'), findsNothing);
      await closeApp(t);
    });
  });

  testWidgets('CARD-15: the switch leaves it out of spending', (t) async {
    final m = await open(t, (m) => TransactionSheet(expense: sample.txs[1]));
    await t.tap(find.byType(Switch));
    await frames(t);
    expect(m.expenses.rows['t2']!.isCountedAsSpend, isFalse);
    await closeApp(t);
  });

  testWidgets('Looks right confirms it and closes', (t) async {
    final m = await open(t, (m) => TransactionSheet(expense: sample.txs[0]));
    await tap(t, 'Looks right');
    expect(m.expenses.rows['t1']!.needsReview, isFalse);
    expect(find.byType(TransactionSheet), findsNothing);
    await closeApp(t);
  });

  testWidgets('MOB-14: Delete waits for Undo, and really deletes without it', (t) async {
    final m = await open(t, (m) => TransactionSheet(expense: sample.txs[1]));
    await tap(t, 'Delete');
    expect(m.expenses.rows.containsKey('t2'), isTrue);
    await tap(t, 'Undo');
    await t.pump(const Duration(seconds: 12));
    expect(m.expenses.rows.containsKey('t2'), isTrue);
    await closeApp(t);

    final n = await open(t, (m) => TransactionSheet(expense: sample.txs[1]));
    await tap(t, 'Delete');
    await t.pump(const Duration(seconds: 12));
    await frames(t);
    expect(n.expenses.rows.containsKey('t2'), isFalse);
    await closeApp(t);
  });

  group('The form', () {
    testWidgets('FORM-01: amount, category, Save', (t) async {
      final m = await open(t, (_) => const AddExpenseSheet());
      await t.enterText(amount(), '460');
      await tap(t, 'Food & Drinks');
      await tap(t, 'Save');
      final e = m.expenses.rows.values.last;
      expect(m.expenses.rows, hasLength(sample.txs.length + 1));
      expect((e.amount, e.categoryId, e.accountId, daysUntil(e.date)), (460.0, 'food', 'hdfc', 0));
      expect(find.text('₹460 spent, added to Food & Drinks'), findsOneWidget);
      await closeApp(t);
    });

    testWidgets('the message masks the amount while amounts are hidden', (t) async {
      await open(t, (_) => const AddExpenseSheet(), hidden: true);
      await t.enterText(amount(), '460');
      await tap(t, 'Save');
      expect(find.textContaining('460'), findsNothing);
      expect(find.textContaining('₹ •••• spent'), findsOneWidget);
      await closeApp(t);
    });

    testWidgets('FORM-04: refuses blank, 0, words and negatives; takes commas and paise', (t) async {
      final m = await open(t, (_) => const AddExpenseSheet());
      for (final (typed, message) in [
        ('', 'Enter an amount'),
        ('0', 'Enter an amount above 0, such as 1,250 or 99.50'),
        ('abc', 'Enter an amount above 0, such as 1,250 or 99.50'),
        ('-5', 'Enter an amount above 0, such as 1,250 or 99.50'),
      ]) {
        await t.enterText(amount(), typed);
        await tap(t, 'Save');
        expect(find.text(message), findsOneWidget, reason: '"$typed"');
        expect(t.widget<TextField>(amount()).focusNode!.hasFocus, isTrue);
      }
      expect(m.expenses.writes, 0);
      await t.enterText(amount(), '1,23,456.50');
      await tap(t, 'Save');
      expect(m.expenses.rows.values.last.amount, 123456.50);
      await closeApp(t);
    });

    testWidgets('FORM-03: a rule fills the category, a choice by hand stays', (t) async {
      final m = await open(t, (_) => const AddExpenseSheet());
      m.expenses.rules['third wave coffee'] = const CategorySelection('shopping', '');
      await t.enterText(field('Merchant (optional)'), 'third');
      await frames(t, 2);
      await tap(t, 'Third Wave Coffee');
      expect(find.text('From your rule for Third Wave Coffee'), findsOneWidget);
      expect(t.widget<AppChip>(find.widgetWithText(AppChip, 'Shopping')).selected, isTrue);

      await tap(t, 'Groceries');
      await t.enterText(field('Merchant (optional)'), 'Third Wave');
      await t.testTextInput.receiveAction(TextInputAction.next);
      await frames(t);
      expect(t.widget<AppChip>(find.widgetWithText(AppChip, 'Groceries')).selected, isTrue);
      await closeApp(t);
    });

    testWidgets('FORM-07: a split must add up', (t) async {
      final m = await open(t, (_) => AddExpenseSheet(expense: sample.txs[2]));
      final part = find.descendant(of: find.widgetWithText(AppTextField, 'Amount'), matching: find.byType(TextField));
      await t.enterText(part.last, '1400');
      await t.pump();
      expect(find.text('₹50 left'), findsOneWidget);
      await tap(t, 'Save changes');
      expect(find.text('The parts of the split must add up to the amount.'), findsOneWidget);
      expect(m.expenses.writes, 0);
      await t.enterText(part.last, '1450');
      await t.pump();
      expect(find.text('Adds up'), findsOneWidget);
      await tap(t, 'Save changes');
      expect(m.expenses.rows['t3']!.splits.last.amount, 1450);
      await closeApp(t);
    });

    testWidgets('FORM-08: opening and saving changes nothing, for every kind', (t) async {
      final world = World(accounts: sample.accounts, txs: [
        ...sample.txs,
        tx('web1', 5000, 'Landlord', 'housing', method: 'net_banking', note: 'June', spread: 12),
        tx('web2', 700, 'Tailor', 'shopping', method: 'cheque', account: 'gone'),
        tx('card', 9000, '', 'transfers', sub: 'transfers.card_payment', to: 'card'),
        tx('refund', -300, 'Amazon', 'income', counted: false),
      ]);
      for (final e in world.txs) {
        final m = await open(t, (_) => AddExpenseSheet(expense: e), world: world);
        await tap(t, 'Save changes');
        Map<String, dynamic> plain(Expense x) => x.toJson()..remove('needsReview')..remove('updatedAt');
        expect(plain(m.expenses.rows[e.id]!), plain(e), reason: e.id);
        expect(m.expenses.rules, isEmpty, reason: 'nothing was chosen');
        await closeApp(t);
      }
    });

    testWidgets('FORM-09, FORM-11: a failed save keeps the form; retry and double taps add one', (t) async {
      final m = await open(t, (_) => const AddExpenseSheet());
      m.expenses.fail = true;
      await t.enterText(amount(), '460');
      await tap(t, 'Save');
      expect(find.text("Couldn't save. Your changes are still here. Try again."), findsOneWidget);
      expect(t.widget<TextField>(amount()).controller!.text, '460');
      m.expenses.fail = false;
      final button = find.text('Try again');
      await t.tap(button);
      await t.tap(button, warnIfMissed: false);
      await frames(t);
      expect(m.expenses.rows, hasLength(sample.txs.length + 1));
      await closeApp(t);
    });

    testWidgets('FORM-06: changing the kind keeps what was typed', (t) async {
      await open(t, (_) => const AddExpenseSheet());
      await t.enterText(amount(), '460');
      await t.enterText(field('Merchant (optional)'), 'Ravi');
      for (final kind in ['Income', 'Transfer', 'Expense']) {
        await tap(t, kind);
      }
      expect(t.widget<TextField>(amount()).controller!.text, '460');
      expect(find.text('Ravi'), findsOneWidget);
      await closeApp(t);
    });

    testWidgets('FORM-12: closing asks only when something changed', (t) async {
      await open(t, (_) => const AddExpenseSheet());
      await t.tap(find.byTooltip('Close'));
      await frames(t);
      expect(find.byType(AddExpenseSheet), findsNothing);
      await closeApp(t);

      await open(t, (_) => const AddExpenseSheet());
      await t.enterText(amount(), '4');
      for (final close in <Future<void> Function()>[
        () => t.tap(find.byTooltip('Close')),
        () => t.tapAt(const Offset(180, 20)),
        () async => await t.binding.handlePopRoute(),
        () => t.drag(find.text('Add transaction'), const Offset(0, 300)),
      ]) {
        await close();
        await frames(t);
        expect(find.text('Discard changes?'), findsOneWidget);
        await tap(t, 'Keep editing');
      }
      expect(find.byType(AddExpenseSheet), findsOneWidget);
      await t.tap(find.byTooltip('Close'));
      await frames(t);
      await tap(t, 'Discard');
      expect(find.byType(AddExpenseSheet), findsNothing);
      await closeApp(t);
    });
  });
}
