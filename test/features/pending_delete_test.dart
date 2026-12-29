import 'dart:io';

import 'package:fiscora/app_shell.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/app_bottom_nav.dart';
import 'package:fiscora/core/widgets/app_dialogs.dart';
import 'package:fiscora/features/accounts/services/account_providers.dart';
import 'package:fiscora/features/expenses/services/expense_providers.dart';
import 'package:fiscora/features/expenses/services/pending_deletes.dart';
import 'package:fiscora/features/networth/services/networth_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../core/sync/sync_test_fakes.dart';
import '../support/app_harness.dart';
import '../support/form_steps.dart';
import '../support/memory_repos.dart';
import '../test_isar.dart';

/// The 8 seconds in which a deleted transaction can come back.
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

  late Memory m;
  late ProviderContainer c;
  Future<BuildContext> open(WidgetTester t) async {
    m = Memory(sample);
    await pumpApp(t, page: AppShell(user: FakeUser()), world: sample, device: tall, records: m.overrides);
    await t.tap(find.descendant(of: find.byType(AppBottomNav), matching: find.text('Transactions')));
    await frames(t);
    final context = t.element(find.byType(AppBottomNav));
    c = ProviderScope.containerOf(context);
    return context;
  }

  Future<void> swipe(WidgetTester t, String id) async {
    await t.drag(find.byKey(ValueKey('tx-$id')), const Offset(-390, 0));
    await frames(t);
  }

  double balance(String id) => c.read(visibleAccountsProvider).value!.firstWhere((a) => a.id == id).currentBalance;

  testWidgets('the balance and net worth leave it out with the totals, and Undo puts all back', (t) async {
    await open(t);
    final before = balance('hdfc');
    final worth = c.read(localNetWorthProvider).netWorth;
    await swipe(t, 't2'); // 460 spent
    expect(c.read(visibleExpensesProvider).value!.any((e) => e.id == 't2'), isFalse);
    expect(balance('hdfc'), before + 460);
    expect(c.read(localNetWorthProvider).netWorth, worth + 460);
    await tapText(t, 'Undo');
    expect(balance('hdfc'), before);
    await closeApp(t);
  });

  testWidgets('a transfer counts on both accounts', (t) async {
    await open(t);
    final (bank, card) = (balance('hdfc'), balance('card'));
    await swipe(t, 't4'); // 10,000 from the bank to the card
    expect((balance('hdfc'), balance('card')), (bank + 10000, card + 10000), reason: 'more in the bank, more owed');
    await closeApp(t);
  });

  testWidgets('a balance typed meanwhile is the balance after the delete', (t) async {
    await open(t);
    await swipe(t, 't2');
    await t.runAsync(() => c.read(accountNotifierProvider.notifier).updateAccountBalance('hdfc', 5000));
    // The stored balance still counts the 460 spent.
    expect(m.accounts.balances['hdfc'], 4540);
    await t.pump();
    expect(balance('hdfc'), 5000);
    await closeApp(t);
  });

  testWidgets('another message does not end the Undo', (t) async {
    final context = await open(t);
    await swipe(t, 't2');
    showAppToast(context, 'Spent ₹90 at Metro');
    await t.pump(const Duration(milliseconds: 400));
    await frames(t, 2);
    expect(find.text('Spent ₹90 at Metro'), findsOneWidget);
    expect(m.expenses.rows, contains('t2'));
    for (var i = 0; i < 20 && find.text('Transaction deleted').evaluate().isEmpty; i++) {
      await frames(t, 1);
    }
    await frames(t, 2);
    await tapText(t, 'Undo');
    await t.pump(const Duration(seconds: 20));
    expect(m.expenses.rows, contains('t2'));
    expect(c.read(pendingDeletesProvider), isEmpty);
    await closeApp(t);
  });

  testWidgets('another message, and no Undo: it goes in the end', (t) async {
    final context = await open(t);
    await swipe(t, 't2');
    showAppToast(context, 'Spent ₹90 at Metro');
    for (var i = 0; i < 80; i++) {
      await frames(t, 1);
    }
    expect(m.expenses.rows, isNot(contains('t2')));
    expect(find.byType(SnackBar), findsNothing);
    await closeApp(t);
  });

  testWidgets('a delete that fails brings the row back and says so', (t) async {
    await open(t);
    m.expenses.fail = true;
    await swipe(t, 't2');
    await t.pump(const Duration(seconds: 9));
    await frames(t);
    expect(c.read(pendingDeletesProvider), isEmpty);
    expect(find.byKey(const ValueKey('tx-t2')), findsOneWidget);
    expect(find.textContaining("Couldn't delete that"), findsOneWidget);
    expect(t.takeException(), isNull);
    await closeApp(t);
  });

  testWidgets('commit deletes at once, and the old Undo is gone', (t) async {
    await open(t);
    await swipe(t, 't2');
    final done = c.read(pendingDeletesProvider.notifier).commit();
    await frames(t);
    expect(await done, isTrue);
    expect(m.expenses.rows, isNot(contains('t2')));
    expect(find.text('Undo'), findsNothing);
    await t.pump(const Duration(seconds: 12));
    expect(t.takeException(), isNull);
    await closeApp(t);
  });

  testWidgets('MOB-03, MOB-07: the list shows clearly down to the bar, and a message takes its place', (t) async {
    await open(t);
    void check(String when) {
      final button = t.getRect(find.byType(FloatingActionButton));
      final bar = t.getRect(find.byType(AppBottomNav));
      expect(button.bottom, lessThanOrEqualTo(bar.top), reason: when);
      // Nothing is painted over the list: no fade or band above the bar.
      final painted = find.descendant(
        of: find.byType(BottomEdge),
        matching: find.byWidgetPredicate((w) => w is DecoratedBox || w is ColoredBox || w is ShaderMask || w is BackdropFilter),
      );
      for (final e in painted.evaluate()) {
        expect(t.getSize(find.byWidget(e.widget)).width, lessThanOrEqualTo(AddButton.size), reason: when);
      }
    }

    check('at the top');
    final list = find.byType(CustomScrollView).hitTestable().last;
    await t.drag(list, const Offset(0, -300));
    await frames(t);
    check('scrolled down');
    await t.drag(list, const Offset(0, 60));
    await frames(t);
    check('back up');
    await swipe(t, 't2');
    expect(find.byType(FloatingActionButton).hitTestable(), findsNothing);
    final toast = t.getRect(find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first);
    final button = t.getRect(find.byType(FloatingActionButton));
    expect(toast.bottom, closeTo(button.bottom, 1));
    await closeApp(t);
  });
}
