import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/app_shell.dart';
import 'package:fiscora/core/providers/repository_providers.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/transaction_tile.dart';
import 'package:fiscora/features/accounts/services/account_providers.dart';
import 'package:fiscora/features/budget/widgets/budget_limit_sheets.dart';
import 'package:fiscora/features/expenses/screens/expenses_screen.dart';
import 'package:fiscora/features/expenses/services/expense_providers.dart';
import 'package:fiscora/features/investments/services/investment_providers.dart';
import 'package:fiscora/features/loans/services/loan_providers.dart';
import 'package:fiscora/splash_screen.dart';

import 'core/sync/sync_test_fakes.dart';
import 'support/app_harness.dart';
import 'support/form_steps.dart';
import 'support/memory_repos.dart';
import 'support/screens.dart';
import 'test_isar.dart';

/// What whole screens do: failures, nothing recorded, filters, long lists,
/// the keyboard, wide screens.
void main() {
  late Directory dir;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    clockForTesting = () => testNow;
    await loadFonts();
    dir = await openTestIsar();
    SyncEngine.instanceForTesting = SyncEngine.forTesting(FakeSyncApiClient());
    mockChannels();
  });
  tearDownAll(() async {
    clockForTesting = DateTime.now;
    SyncEngine.instanceForTesting = null;
    await closeTestIsar(dir);
  });

  const tabs = ['home', 'transactions', 'budget', 'loans', 'investments', 'net_worth'];

  group('MOB-11 (B9): a failed read has a plain message', () {
    Stream<List<T>> broken<T>() => Stream.error(StateError('Exception: secret detail'));
    for (final name in tabs) {
      testWidgets(name, (t) async {
        await pumpApp(t, page: shown[name]!.page!(sample), world: sample, device: tall, records: [
          expenseRepositoryProvider.overrideWithValue(MemoryExpenses(const [])),
          accountRepositoryProvider.overrideWithValue(MemoryAccounts(const [])),
          accountsStreamProvider.overrideWith((ref) => broken()),
          expensesStreamProvider.overrideWith((ref) => broken()),
          loansStreamProvider.overrideWith((ref) => broken()),
          investmentsStreamProvider.overrideWith((ref) => broken()),
          budgetProvider.overrideWith((ref) async => throw StateError('Exception: secret detail')),
        ]);
        await shown[name]!.then?.call(t);
        expect(find.text('Try again'), findsWidgets);
        expect(find.textContaining(RegExp('Exception|StateError|Bad state|secret')), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await closeApp(t);
      });
    }
  });

  group('MOB-12: nothing recorded yet', () {
    for (final name in tabs) {
      testWidgets(name, (t) async {
        await pumpApp(t, page: shown[name]!.page!(const World()), world: const World(), device: tall);
        await shown[name]!.then?.call(t);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.textContaining(RegExp('NaN|Infinity|null')), findsNothing);
        expect(find.byWidgetPredicate((w) => w is OutlinedButton || w is FilledButton || w is TextButton), findsWidgets,
            reason: 'there is something to do next');
        await closeApp(t);
      });
    }
  });

  testWidgets('the splash logo is in the middle, where the launch screen has it', (t) async {
    await pumpApp(t, page: const SplashScreen(), world: sample);
    expect(t.getCenter(find.byType(Image)), const Offset(180, 390));
    await closeApp(t);
  });

  testWidgets('MOB-10 (B8): Set limits opens the limits', (t) async {
    await pumpApp(t, page: const ExpensesScreen(), world: sample, device: tall);
    await tapText(t, 'Set limits');
    expect(find.byType(BudgetLimitsSheet), findsOneWidget);
    await closeApp(t);
  });

  Future<Memory> openTransactions(WidgetTester t, {World? world}) async {
    final m = Memory(world ?? sample);
    await pumpApp(t,
        page: const ExpensesScreen(initialTab: 1), world: world ?? sample, device: tall, records: m.overrides);
    return m;
  }

  testWidgets('MOB-14: two swiped in a row can both be undone, for 8 seconds after the last', (t) async {
    final m = await openTransactions(t);
    Future<void> swipe(String id) async {
      await t.drag(find.byKey(ValueKey('tx-$id')), const Offset(-390, 0));
      await frames(t);
      expect(find.byKey(ValueKey('tx-$id')), findsNothing);
    }

    await swipe('t2');
    await swipe('t7');
    expect(find.text('2 transactions deleted'), findsOneWidget);
    expect(m.expenses.rows.keys, containsAll(['t2', 't7']), reason: 'not deleted while Undo shows');
    await tapText(t, 'Undo');
    expect(find.byKey(const ValueKey('tx-t2')), findsOneWidget);
    expect(find.byKey(const ValueKey('tx-t7')), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
    expect(m.expenses.rows.keys, containsAll(['t2', 't7']));

    await swipe('t2');
    await swipe('t7');
    await t.pump(const Duration(seconds: 9));
    await frames(t);
    expect(m.expenses.rows.keys, isNot(anyOf(contains('t2'), contains('t7'))));
    await closeApp(t);
  });

  testWidgets('MOB-18: totals follow the search, and an empty result can be cleared', (t) async {
    await openTransactions(t);
    await t.enterText(find.byType(TextField), 'bigbasket');
    await frames(t);
    expect(find.byType(TransactionTile), findsNWidgets(5), reason: 'all months');
    // 2,310.50 + 1,500 + 1,310 + 1,000 + 900
    expect(find.text('₹7,020.50'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'nothing like this');
    await frames(t);
    expect(find.text('No matches'), findsOneWidget);
    await tapText(t, 'Clear filters');
    expect(find.text('No matches'), findsNothing);
    expect(find.byType(TransactionTile), findsWidgets);
    await closeApp(t);
  });

  testWidgets('MOB-19: 5,000 transactions, 300 on one day, are built as they come into view', (t) async {
    final many = World(accounts: sample.accounts, txs: [
      for (var i = 0; i < 300; i++) tx('d$i', 10, 'Shop $i', 'food'),
      for (var i = 0; i < 4700; i++) tx('m$i', 10, 'Other $i', 'food', days: 1 + i % 25),
    ]);
    await pumpApp(t, page: const ExpensesScreen(initialTab: 1), world: many);
    expect(find.byType(TransactionTile).evaluate().length, lessThan(40));
    await t.drag(find.byType(CustomScrollView).last, const Offset(0, -5000));
    await frames(t);
    expect(find.byType(TransactionTile).evaluate().length, inInclusiveRange(1, 40));
    await closeApp(t);
  });

  testWidgets('MOB-07: the add button stays for a screen reader', (t) async {
    Future<double> opacity({required bool visible, required bool reader}) async {
      await t.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(accessibleNavigation: reader),
            child: AddButton(visible: visible),
          ),
        ),
      ));
      await t.pumpAndSettle();
      return t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    }

    expect(await opacity(visible: true, reader: false), 1);
    expect(await opacity(visible: false, reader: false), 0);
    expect(await opacity(visible: false, reader: true), 1);
  });

  group('MOB-16, FORM-02: with the keyboard up at 320x640, the field and Save both show', () {
    const keyboard = 260.0;
    final forms = shown.entries.where((e) =>
        e.value.sheet != null && e.value.then == null && e.value.only == null && RegExp('^(add|edit)_|adjust|repay|limit|value').hasMatch(e.key));
    test('covers the forms', () => expect(forms.length, greaterThan(8), reason: '${forms.map((e) => e.key)}'));
    for (final MapEntry(key: name, value: item) in forms) {
      testWidgets(name, (t) async {
        await pumpApp(t, sheet: (_) => item.sheet!(sample), world: sample, device: small, keyboard: keyboard);
        final fields = find.byType(TextField);
        if (fields.evaluate().isEmpty) return closeApp(t);
        await t.showKeyboard(fields.first);
        await frames(t);
        const bottom = 640 - keyboard;
        final field = t.getRect(fields.first);
        expect(field.top, greaterThanOrEqualTo(0));
        expect(field.bottom, lessThanOrEqualTo(bottom));
        final save = find.byType(FilledButton).last;
        expect(t.getRect(save).bottom, lessThanOrEqualTo(bottom));
        expect(t.getRect(save).top, greaterThanOrEqualTo(field.top));
        await closeApp(t);
      });
    }
  });

  group('MOB-32: rotated and on a tablet', () {
    for (final device in <Device>[
      (name: 'rotated', size: const Size(780, 360), text: 1, insets: EdgeInsets.zero),
      (name: 'tablet', size: const Size(900, 1200), text: 1, insets: EdgeInsets.zero),
    ]) {
      for (final MapEntry(key: name, value: item) in shown.entries) {
        testWidgets('${device.name} $name', (t) async {
          final world = item.only ?? dense;
          await pumpApp(t,
              page: item.page?.call(world),
              sheet: item.sheet == null ? null : (_) => item.sheet!(world),
              world: world,
              device: device);
          await item.then?.call(t);
          for (final tile in find.byType(TransactionTile).evaluate()) {
            expect((tile.renderObject! as RenderBox).size.width, lessThanOrEqualTo(600));
          }
          await closeApp(t);
        });
      }
    }
  });

  test('ALL-07: weights, spacing, case and icons in the source', () {
    final wrong = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = f.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart') || path.endsWith('.g.dart')) continue;
      for (final (i, line) in f.readAsLinesSync().indexed) {
        final bad = RegExp(r'FontWeight\.(w[123789]00|bold)').hasMatch(line) ||
            RegExp(r'Icons\.\w+_(rounded|sharp)\b').hasMatch(line) ||
            RegExp(r'fontSize: ([0-9]|1[01])(\.\d+)?\b').hasMatch(line) ||
            (line.contains('letterSpacing') && !path.endsWith('app_text_styles.dart'));
        if (bad) wrong.add('$path:${i + 1} ${line.trim()}');
      }
    }
    expect(wrong, isEmpty);
  });
}
