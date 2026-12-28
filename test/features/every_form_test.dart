import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/repositories/i_category_repository.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/widgets/app_fields.dart';
import 'package:fiscora/core/widgets/app_sheet.dart';
import 'package:fiscora/features/accounts/presentation/screens/add_edit_account_sheet.dart';
import 'package:fiscora/features/accounts/presentation/widgets/adjust_balance_sheet.dart';
import 'package:fiscora/features/budget/widgets/budget_limit_sheets.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/categories/services/category_providers.dart';
import 'package:fiscora/features/categories/services/category_resolver.dart';
import 'package:fiscora/features/categories/widgets/edit_category_sheet.dart';
import 'package:fiscora/features/customers/customers_screen.dart';
import 'package:fiscora/features/expenses/screens/add_expense_sheet.dart';
import 'package:fiscora/features/investments/screens/add_investment_sheet.dart';
import 'package:fiscora/features/investments/screens/investment_value_sheet.dart';
import 'package:fiscora/features/loans/screens/add_loan_sheet.dart';
import 'package:fiscora/features/loans/screens/record_repayment_sheet.dart';

import '../core/sync/sync_test_fakes.dart';
import '../support/app_harness.dart';
import '../support/form_steps.dart';
import '../support/memory_repos.dart';
import '../test_isar.dart';

/// Counts what the forms save that is not in a [Memory].
class _Categories extends Fake implements ICategoryRepository {
  int saved = 0;
  @override
  Future<void> saveCategory(Category category) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    saved++;
  }
}

class _Api extends FakeSyncApiClient {
  int posts = 0;
  @override
  late final Dio dio = Dio(BaseOptions(baseUrl: 'http://test.invalid'))
    ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.method == 'POST') posts++;
      h.resolve(Response(requestOptions: o, statusCode: 200, data: {'id': '1'}));
    }));
}

/// Every form: how to open it, and what a valid entry is.
final _forms = <String, (Widget Function(), Future<void> Function(WidgetTester))>{
  'transaction': (() => const AddExpenseSheet(), (t) => t.enterText(amountField(), '460')),
  'edit transaction': (() => AddExpenseSheet(expense: sample.txs[1]), (t) => t.enterText(amountField(), '461')),
  'loan': (() => const AddLoanSheet(), (t) async {
    await t.enterText(amountField(), '5000');
    await t.enterText(fieldNamed('Person'), 'Meena');
  }),
  'edit loan': (() => AddLoanSheet(loan: sample.loans[2]), (t) => t.enterText(fieldNamed('Person'), 'Amma 2')),
  'repayment': (() => RecordRepaymentSheet(loan: sample.loans[2]), (t) => t.enterText(amountField(), '700')),
  'investment': (() => const AddInvestmentSheet(), (t) async {
    await t.enterText(amountField(), '5000');
    await t.enterText(fieldNamed('Name'), 'Gold');
    if (fieldNamed('Months').evaluate().isNotEmpty) await t.enterText(fieldNamed('Months'), '12');
  }),
  'edit investment': (
    () => AddInvestmentSheet(investment: sample.investments[0]),
    (t) => t.enterText(fieldNamed('Name'), 'Other fund'),
  ),
  'investment value': (
    () => InvestmentValueSheet(investment: sample.investments[0]),
    (t) => t.enterText(find.byType(TextField).first, '64000'),
  ),
  'account': (() => const AddEditAccountSheet(), (t) => t.enterText(fieldNamed('Name'), 'Axis')),
  'edit account': (
    () => AddEditAccountSheet(account: sample.accounts.first),
    (t) => t.enterText(fieldNamed('Name'), 'HDFC 2'),
  ),
  'balance': (
    () => AdjustBalanceSheet(account: sample.accounts.first),
    (t) => t.enterText(find.byType(TextField).first, '99'),
  ),
  'budget limit': (
    () => BudgetLimitSheet(category: CategoryResolver.systemById['groceries']!, limit: 10000),
    (t) => t.enterText(find.byType(TextField).first, '9000'),
  ),
  'category': (() => const EditCategorySheet(), (t) => t.enterText(find.byType(TextField).first, 'Pets')),
  'customer': (() => const AddCustomerSheet(), (t) => t.enterText(fieldNamed('Name'), 'Meena Stores')),
};

void main() {
  setUpForms();
  late Directory dir;
  setUpAll(() async {
    dir = await openTestIsar();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(FakeSyncApiClient());
  });
  tearDownAll(() async {
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  late Memory m;
  late _Categories categories;
  late _Api api;
  Future<void> open(WidgetTester t, Widget sheet, {Device device = usual, double keyboard = 0}) async {
    m = Memory(sample);
    categories = _Categories();
    api = _Api();
    await pumpApp(t,
        sheet: (_) => sheet,
        world: sample,
        device: device,
        keyboard: keyboard,
        api: api,
        records: m.overrides,
        overrides: [categoryRepositoryProvider.overrideWithValue(categories)]);
  }

  bool isOpen() => find.byType(AppSheet).evaluate().isNotEmpty;

  for (final MapEntry(key: name, value: (sheet, fill)) in _forms.entries) {
    testWidgets('MOB-15, FORM-11: two quick taps on Save, $name', (t) async {
      await open(t, sheet());
      await fill(t);
      await t.pump();
      final save = find.byType(FilledButton).last;
      await t.tap(save);
      await t.tap(save, warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 5));
      await t.tap(save, warnIfMissed: false);
      await frames(t, 10);
      expect(isOpen(), isFalse, reason: 'saved and closed');
      final saves = m.loans.writes + m.investments.writes + m.accounts.writes + m.expenses.writes + categories.saved + api.posts;
      // A repayment is also a transaction.
      expect(saves, name == 'repayment' ? 2 : 1);
      await closeApp(t);
    });

    testWidgets('MOB-17, FORM-12: closing asks only after a change, every way, $name', (t) async {
      final ways = <String, Future<void> Function()>{
        'Close': () => t.tap(find.byTooltip('Close').first),
        'back': () => t.binding.handlePopRoute(),
        'the page behind': () => t.tapAt(const Offset(180, 10)),
        // From the title, slowly enough not to be a fling.
        'drag': () => t.timedDragFrom(t.getTopLeft(find.byType(AppSheet)) + const Offset(120, 10), const Offset(0, 300),
            const Duration(milliseconds: 600)),
        'fling': () => t.flingFrom(t.getTopLeft(find.byType(AppSheet)) + const Offset(120, 10), const Offset(0, 90), 1500),
        'Escape': () => t.sendKeyEvent(LogicalKeyboardKey.escape),
      };
      for (final MapEntry(key: way, value: close) in ways.entries) {
        await open(t, sheet());
        await close();
        await frames(t);
        expect(find.text('Discard changes?'), findsNothing, reason: '$way, unchanged');
        expect(isOpen(), isFalse, reason: '$way, unchanged');
        await closeApp(t);

        await open(t, sheet());
        await fill(t);
        await t.pump();
        await close();
        await frames(t);
        expect(find.text('Discard changes?'), findsOneWidget, reason: way);
        await t.tap(find.text('Keep editing'));
        await frames(t);
        expect(isOpen(), isTrue, reason: way);
        await close();
        await frames(t);
        await t.tap(find.text('Discard'));
        await frames(t);
        expect(isOpen(), isFalse, reason: way);
        expect(m.loans.writes + m.investments.writes + m.accounts.writes + m.expenses.writes + categories.saved + api.posts, 0);
        await closeApp(t);
      }
    });

    testWidgets('MOB-16: each field in turn shows above the keyboard with Save, $name', (t) async {
      const keyboard = 260.0;
      await open(t, sheet(), device: small, keyboard: keyboard);
      if (find.text('More details').evaluate().isNotEmpty) await tapText(t, 'More details');
      final count = find.byType(TextField).evaluate().length;
      for (var i = 0; i < count; i++) {
        final field = find.byType(TextField).at(i);
        // As a tap does: on a field that can be seen.
        FocusManager.instance.primaryFocus?.unfocus();
        await t.ensureVisible(field);
        await frames(t, 1);
        await t.showKeyboard(field);
        await frames(t, 3);
        final save = t.getRect(find.byType(FilledButton).last);
        final rect = t.getRect(field);
        expect(rect.top, greaterThanOrEqualTo(0), reason: 'field $i');
        expect(rect.bottom, lessThanOrEqualTo(save.top), reason: 'field $i');
        expect(save.bottom, lessThanOrEqualTo(640 - keyboard));
      }
      await closeApp(t);
    });

    testWidgets('FORM-20: names, "optional", and the order of the screen, $name', (t) async {
      final handle = t.ensureSemantics();
      await open(t, sheet(), device: tall);
      if (find.text('More details').evaluate().isNotEmpty) await tapText(t, 'More details');
      // What a screen reader reaches, in its order.
      final nodes = t.semantics.simulatedAccessibilityTraversal();
      final texts = [for (final n in nodes) if (n.getSemanticsData().flagsCollection.isTextField) n];
      expect(texts, isNotEmpty);
      for (final n in texts) {
        expect(n.getSemanticsData().label, isNotEmpty);
      }
      double top(SemanticsNode n) {
        var r = n.rect;
        for (SemanticsNode? p = n; p != null; p = p.parent) {
          if (p.transform != null) r = MatrixUtils.transformRect(p.transform!, r);
        }
        return r.top;
      }

      final tops = [for (final n in texts) top(n)];
      expect(tops, [...tops]..sort(), reason: 'read from top to bottom');
      for (final f in t.widgetList<AppTextField>(find.byType(AppTextField)).where((f) => f.optional)) {
        expect(find.semantics.byLabel(RegExp('${RegExp.escape(f.label)}.*optional', dotAll: true)), findsAtLeast(1),
            reason: f.label);
      }

      // Tab goes through the fields in the same order.
      final seen = <double>[];
      await t.showKeyboard(find.byType(TextField).first);
      for (var i = 0; i < 60; i++) {
        final focused = FocusManager.instance.primaryFocus?.context;
        final field = focused?.findAncestorWidgetOfExactType<EditableText>() ?? focused?.findAncestorWidgetOfExactType<TextField>();
        if (field != null) {
          final y = (focused!.findRenderObject()! as RenderBox).localToGlobal(Offset.zero).dy;
          if (seen.contains(y)) break;
          seen.add(y);
        }
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
      }
      expect(seen, [...seen]..sort());
      handle.dispose();
      await closeApp(t);
    });
  }

  testWidgets('FORM-20: a mistake is read out, and saving is announced', (t) async {
    final handle = t.ensureSemantics();
    await open(t, const AddLoanSheet());
    await tapText(t, 'Save');
    for (final e in t.widgetList<Text>(find.textContaining(RegExp('^Enter ')))) {
      expect(find.semantics.byLabel(RegExp(RegExp.escape(e.data!))), findsAtLeast(1), reason: e.data);
    }
    expect(find.textContaining(RegExp('^Enter ')), findsWidgets);
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<AmountField>(), isNotNull,
        reason: 'goes to the first mistake');

    await t.enterText(amountField(), '5000');
    await t.enterText(fieldNamed('Person'), 'Meena');
    await t.tap(find.byType(FilledButton).last);
    await t.pump(const Duration(milliseconds: 5));
    expect(find.semantics.byLabel(RegExp('Saving')), findsAtLeast(1));
    await frames(t);
    handle.dispose();
    await closeApp(t);
  });

  testWidgets('FORM-05: a mistake inside closed More details opens it and goes there', (t) async {
    // A customer's GSTIN is checked and is under More details.
    await open(t, const AddCustomerSheet(), device: small);
    await t.enterText(fieldNamed('Name'), 'Meena Stores');
    await tapText(t, 'More details');
    await t.enterText(fieldNamed('GSTIN'), '123');
    await tapText(t, 'More details');
    expect(fieldNamed('GSTIN'), findsNothing);
    await tapText(t, 'Save');
    expect(fieldNamed('GSTIN').hitTestable(), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<AppTextField>()?.label, startsWith('GSTIN'));
    expect(api.posts, 0);
    await closeApp(t);
  });

  group('FORM-09: a failed save keeps the form, and trying again saves once', () {
    for (final name in ['loan', 'account', 'edit account', 'balance', 'investment value']) {
      testWidgets(name, (t) async {
        final (sheet, fill) = _forms[name]!;
        await open(t, sheet());
        final (loans, accounts, investments) = (m.loans, m.accounts, m.investments);
        loans.fail = accounts.fail = investments.fail = true;
        await fill(t);
        final typed = [for (final f in t.widgetList<TextField>(find.byType(TextField))) f.controller!.text];
        await t.tap(find.byType(FilledButton).last);
        await frames(t);
        expect(isOpen(), isTrue);
        expect([for (final f in t.widgetList<TextField>(find.byType(TextField))) f.controller!.text], typed);
        expect(find.textContaining("Couldn't save"), findsOneWidget);
        loans.fail = accounts.fail = investments.fail = false;
        await t.tap(find.byType(FilledButton).last);
        await frames(t);
        expect(isOpen(), isFalse);
        expect(loans.writes + accounts.writes + investments.writes, 1);
        await closeApp(t);
      });
    }
  });

  testWidgets('name and balance of an account are saved in one go', (t) async {
    await open(t, AddEditAccountSheet(account: sample.accounts.first));
    await t.enterText(fieldNamed('Name'), 'HDFC Joint');
    await t.enterText(fieldNamed('Balance'), '500');
    await t.tap(find.byType(FilledButton).last);
    await frames(t);
    final a = m.accounts.rows['hdfc']!;
    expect((a.name, a.currentBalance, m.accounts.writes), ('HDFC Joint', 500, 1));
    await closeApp(t);
  });

  testWidgets('a repayment that arrives while the loan is being edited stays', (t) async {
    final amma = sample.loans[2];
    await open(t, AddLoanSheet(loan: amma));
    await t.enterText(fieldNamed('Person'), 'Amma 2');
    // From a sync, in the meantime.
    final now = amma.copyWith(repayments: [...amma.repayments, sample.loans[0].repayments.first]);
    await t.runAsync(() => m.loans.updateLoan(now));
    await frames(t);
    await t.tap(find.byType(FilledButton).last);
    await frames(t);
    final saved = m.loans.rows['amma']!;
    expect((saved.name, saved.repayments.length), ('Amma 2', 2));
    await closeApp(t);
  });

  group('FORM-17: a fund', () {
    for (final way in ['Monthly', 'One-time']) {
      testWidgets('$way opens again as it was saved', (t) async {
        await open(t, const AddInvestmentSheet());
        await t.tap(find.byType(SelectField).first);
        await frames(t);
        await tapText(t, 'Mutual fund');
        await tapText(t, way);
        await t.enterText(amountField(), '2500');
        await t.enterText(fieldNamed('Name'), 'Index fund');
        if (fieldNamed('Months').evaluate().isNotEmpty) await t.enterText(fieldNamed('Months'), '24');
        await t.tap(find.byType(FilledButton).last);
        await frames(t);
        expect(isOpen(), isFalse);
        final saved = m.investments.rows.values.last;
        expect(saved.name, 'Index fund');
        await closeApp(t);

        await open(t, AddInvestmentSheet(investment: saved));
        expect(t.widget<TextField>(amountField()).controller!.text, '2,500');
        final chosen = find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isSelected == ui.Tristate.isTrue);
        final handle = t.ensureSemantics();
        await t.pump();
        expect(chosen.evaluate().map((n) => n.getSemanticsData().label), contains(contains(way)));
        handle.dispose();
        await t.tap(find.byType(FilledButton).last);
        await frames(t);
        final again = m.investments.rows[saved.id];
        if (again != null) {
          expect((again.type, again.monthlyAmount, again.principal, again.durationMonths),
              (saved.type, saved.monthlyAmount, saved.principal, saved.durationMonths));
        }
        await closeApp(t);
      });
    }
  });
}
