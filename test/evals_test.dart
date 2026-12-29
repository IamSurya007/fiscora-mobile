import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/app_shell.dart';
import 'package:fiscora/core/repositories/i_category_repository.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/sync/sync_overview.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/app_bottom_nav.dart';
import 'package:fiscora/core/widgets/app_controls.dart';
import 'package:fiscora/core/widgets/app_sheet.dart';
import 'package:fiscora/core/widgets/page_parts.dart';
import 'package:fiscora/core/widgets/transaction_tile.dart';
import 'package:fiscora/features/ai_chat/screens/spendly_ai_chat_screen.dart';
import 'package:fiscora/features/ai_chat/services/rag_api_service.dart';
import 'package:fiscora/features/business/business_pnl_screen.dart';
import 'package:fiscora/features/business_card/business_card_screen.dart';
import 'package:fiscora/features/categories/models/category.dart';
import 'package:fiscora/features/categories/screens/manage_categories_screen.dart';
import 'package:fiscora/features/categories/screens/merchant_rules_screen.dart';
import 'package:fiscora/features/categories/services/category_providers.dart';
import 'package:fiscora/features/customers/customers_screen.dart';
import 'package:fiscora/features/expenses/models/ledger_rules.dart';
import 'package:fiscora/features/expenses/screens/expenses_screen.dart';
import 'package:fiscora/features/expenses/screens/review_inbox_screen.dart';
import 'package:fiscora/features/loans/models/loan_model.dart';
import 'package:fiscora/features/loans/domain/emi.dart';
import 'package:fiscora/features/profile/screens/profile_screen.dart';
import 'package:fiscora/features/profile/widgets/sync_status_card.dart';
import 'package:fiscora/features/tax/tax_screen.dart';

import 'core/sync/sync_test_fakes.dart';
import 'support/app_harness.dart';
import 'support/fakes.dart';
import 'support/form_steps.dart';
import 'support/memory_repos.dart';
import 'support/screens.dart';
import 'test_isar.dart';

/// The remaining checks of design/EVALS.md and design/CARDS.md, by number.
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

  void channel(String name, Object? Function(MethodCall) reply) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), (c) async => reply(c));
    addTearDown(mockChannels);
  }

  Finder tab(String name) => find.descendant(of: find.byType(AppBottomNav), matching: find.text(name));
  double highlight(WidgetTester t) => t
      .getCenter(find.descendant(of: find.byKey(const ValueKey('nav-highlight')), matching: find.byType(DecoratedBox)))
      .dx;

  testWidgets('MOB-05: quick taps across the tabs end on the last one', (t) async {
    await pumpApp(t, page: AppShell(user: FakeUser()), world: sample);
    for (final name in ['Loans', 'Invest', 'Transactions', 'Home', 'Invest', 'Loans']) {
      await t.tap(tab(name));
      await t.pump(const Duration(milliseconds: 40));
    }
    await frames(t);
    expect(highlight(t), moreOrLessEquals(t.getCenter(tab('Loans')).dx, epsilon: 1));
    expect(find.byKey(const ValueKey('nav-highlight')), findsOneWidget);
    expect(find.text('You owe, with interest').hitTestable(), findsOneWidget, reason: 'and its page shows');
    expect(t.takeException(), isNull);
    await closeApp(t);
  });

  group('MOB-06: the bar is clear of the system area, and "Transactions" is whole', () {
    for (final (what, inset) in [('no bar', 0.0), ('gestures', 24.0), ('three buttons', 48.0)]) {
      testWidgets('$what, 320 with 1.4x text', (t) async {
        await pumpApp(t,
            page: AppShell(user: FakeUser()),
            world: sample,
            device: (name: what, size: const Size(320, 640), text: 1.4, insets: EdgeInsets.only(top: 24, bottom: inset)));
        final bar = t.getRect(find.descendant(of: find.byType(AppBottomNav), matching: find.byType(Container)).first);
        expect(bar.bottom, lessThanOrEqualTo(640 - inset));
        final label = t.getRect(tab('Transactions'));
        expect(label.left, greaterThanOrEqualTo(bar.left));
        expect(label.right, lessThan(t.getRect(tab('Loans')).left));
        expect(t.renderObject<RenderParagraph>(tab('Transactions')).didExceedMaxLines, isFalse);
        await closeApp(t);
      });
    }
  });

  testWidgets('MOB-07: the add button leaves going down, returns going up, and the last row is clear at the end', (t) async {
    await pumpApp(t, page: AppShell(user: FakeUser()), world: dense, device: small);
    for (final name in ['Home', 'Transactions']) {
      await t.tap(tab(name));
      await frames(t);
      double opacity() => t
          .widget<AnimatedOpacity>(
              find.ancestor(of: find.byType(FloatingActionButton), matching: find.byType(AnimatedOpacity)).first)
          .opacity;
      final list = find
          .byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)
          .hitTestable()
          .first;
      expect(opacity(), 1, reason: name);
      await t.drag(list, const Offset(0, -150));
      await frames(t);
      expect(opacity(), 0, reason: '$name, going down');
      await t.drag(list, const Offset(0, 60));
      await frames(t);
      expect(opacity(), 1, reason: '$name, going up');
      for (var i = 0; i < 12; i++) {
        await t.drag(list, const Offset(0, -600));
        await frames(t, 2);
      }
      await frames(t);
      final bar = t.getRect(find.descendant(of: find.byType(AppBottomNav), matching: find.byType(Container)).first);
      final button = t.getRect(find.byType(FloatingActionButton));
      final edge = opacity() == 1 ? button.top : bar.top;
      for (final tile in find.byType(TransactionTile).hitTestable().evaluate()) {
        final box = tile.renderObject! as RenderBox;
        expect((box.localToGlobal(Offset.zero) & box.size).bottom, lessThanOrEqualTo(edge), reason: '$name at the end');
      }
      await t.drag(list, const Offset(0, 3000));
      await frames(t);
    }
    await closeApp(t);
  });

  group('MOB-18: filters', () {
    Future<void> open(WidgetTester t) =>
        pumpApp(t, page: const ExpensesScreen(initialTab: 1), world: sample, device: tall);
    double spent(WidgetTester t) => t
        .widgetList<TransactionTile>(find.byType(TransactionTile))
        .map((w) => w.expense)
        .where((e) => e.countsAsPersonalSpend)
        .fold(0.0, (s, e) => s + e.amount);
    String shownSpent(WidgetTester t) {
      final row = find.ancestor(of: find.text('Spent'), matching: find.byType(Column)).first;
      return t
          .widgetList<RichText>(find.descendant(of: row, matching: find.byType(RichText)))
          .map((r) => r.text.toPlainText())
          .firstWhere((s) => s.contains('₹'));
    }

    double number(String s) => double.parse(s.replaceAll(RegExp('[^0-9.]'), ''));

    testWidgets('account, category and subcategory: rows, totals and names agree', (t) async {
      for (final (chip, choice, ids) in [
        ('Account', 'Kotak Current', {'t11'}),
        ('Category', 'Groceries', {'t1', 't3', 't7', 't8', 't9'}),
        ('Category', 'Transfers', {'t4'}),
      ]) {
        await open(t);
        await tapText(t, chip);
        final option = find.descendant(of: find.byType(AppSheet), matching: find.text(choice));
        // Long lists build their rows as they come into view.
        for (var i = 0; i < 20 && option.evaluate().isEmpty; i++) {
          await t.drag(find.descendant(of: find.byType(AppSheet), matching: find.byType(Scrollable)).last, const Offset(0, -200));
          await frames(t, 2);
        }
        await t.ensureVisible(option);
        await t.pump();
        await t.tap(option);
        await frames(t);
        expect({for (final w in t.widgetList<TransactionTile>(find.byType(TransactionTile))) w.expense.id}, ids,
            reason: choice);
        expect(find.widgetWithText(AppChip, choice), findsOneWidget, reason: 'the filter is named');
        expect(number(shownSpent(t)), spent(t), reason: choice);
        await tapText(t, 'All');
        expect(find.byType(TransactionTile), findsNWidgets(11));
        await closeApp(t);
      }
    });

    testWidgets('a subcategory, and nothing found offers Clear filters', (t) async {
      final world = World(accounts: sample.accounts, txs: [
        tx('s1', 100, 'Swiggy', 'food', sub: 'food.delivery'),
        tx('s2', 50, 'Cafe', 'food'),
      ]);
      await pumpApp(t, page: const ExpensesScreen(initialTab: 1), world: world, device: tall);
      await tapText(t, 'Category');
      final option = find.descendant(of: find.byType(AppSheet), matching: find.textContaining('elivery')).first;
      await t.ensureVisible(option);
      await t.tap(option);
      await frames(t);
      expect(find.byType(TransactionTile), findsOneWidget);
      expect(number(shownSpent(t)), 100);

      await t.tap(find.byTooltip('Previous month'));
      await frames(t);
      expect(find.text('No matches'), findsOneWidget);
      await tapText(t, 'Clear filters');
      expect(find.widgetWithText(AppChip, 'Category'), findsOneWidget);
      await closeApp(t);
    });
  });

  group('MOB-23: without swiping or dragging', () {
    testWidgets('review and delete', (t) async {
      final m = Memory(sample);
      await pumpApp(t, page: const ReviewInboxScreen(), world: sample, records: m.overrides);
      await tapText(t, 'BigBasket');
      await tapText(t, 'Looks right');
      expect(m.expenses.rows['t1']!.needsReview, isFalse);
      await closeApp(t);

      final n = Memory(sample);
      await pumpApp(t, page: const ReviewInboxScreen(), world: sample, records: n.overrides);
      await tapText(t, 'BigBasket');
      await tapText(t, 'Delete');
      await t.pump(const Duration(seconds: 12));
      expect(n.expenses.rows, isNot(contains('t1')));
      await closeApp(t);
    });

    testWidgets('categories are moved with Move up and Move down', (t) async {
      final repo = _Categories();
      await pumpApp(t, page: const ManageCategoriesScreen(), world: sample, device: tall, overrides: [
        categoryRepositoryProvider.overrideWithValue(repo),
      ]);
      final menus = find.byWidgetPredicate((w) => w is PopupMenuButton<int>);
      final names = [for (final w in t.widgetList<PopupMenuButton<int>>(menus)) w.tooltip!.replaceFirst('Options for ', '')];
      await t.tap(menus.at(1));
      await frames(t);
      expect(find.text('Move down'), findsOneWidget);
      await t.tap(find.text('Move up'));
      await frames(t);
      final order = {for (final c in repo.saved) c.name: c.sortOrder};
      expect(order[names[1]], 0);
      expect(order[names[0]] ?? 100, 100);
      await t.tap(menus.first);
      await frames(t);
      expect(find.text('Move up'), findsNothing, reason: 'it is the first');
      await closeApp(t);
    });
  });

  testWidgets('MOB-27, CARD-51: SMS access changed in system settings shows on return, and off is not red', (t) async {
    var granted = 0;
    channel('flutter.baseflow.com/permissions/methods', (c) => c.method == 'openAppSettings' ? true : granted);
    await pumpApp(t, page: ProfileScreen(user: FakeUser()), world: sample, device: tall);
    Finder value(String s) => find.descendant(
        of: find.ancestor(of: find.text('Bank SMS'), matching: find.byType(Row)).first, matching: find.text(s));
    expect(value('Set up'), findsOneWidget);
    expect(t.widget<Text>(value('Set up')).style!.color, isNot(const Color(0xFFC0293E)));
    for (final (now, text) in [(1, 'On'), (0, 'Set up')]) {
      granted = now;
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await frames(t);
      expect(value(text), findsOneWidget);
    }
    await closeApp(t);
  });

  group('MOB-29: the assistant', () {
    Future<void> ask(WidgetTester t, String text) async {
      await t.enterText(find.byType(TextField), text);
      await frames(t, 2);
      await t.tap(find.byTooltip('Send'), warnIfMissed: false);
      await frames(t);
    }

    testWidgets('2, 3, 500 and 501 characters', (t) async {
      for (final (length, sent, reason) in [(2, false, 'at least 3'), (3, true, ''), (500, true, ''), (501, false, 'Too long')]) {
        final rag = FakeRag();
        await pumpApp(t, page: const SpendlyAiChatScreen(), world: sample, rag: rag);
        await ask(t, 'a' * length);
        expect(rag.asked, hasLength(sent ? 1 : 0), reason: '$length');
        if (!sent) expect(find.textContaining(reason), findsOneWidget);
        await closeApp(t);
      }
    });

    testWidgets('offline says so and keeps the question', (t) async {
      final rag = FakeRag()..error = RagApiException("You're offline. Connect to the internet and try again.");
      await pumpApp(t, page: const SpendlyAiChatScreen(), world: sample, rag: rag);
      await ask(t, 'Where did it go?');
      expect(find.textContaining("You're offline"), findsOneWidget);
      expect(find.text('Where did it go?'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await closeApp(t);
    });

    testWidgets('a 5,000 word answer, a 60 row table, code and web content stay inside the page', (t) async {
      final rag = _LongAnswer();
      for (final width in [320.0, 360.0]) {
        await pumpApp(t,
            page: const SpendlyAiChatScreen(),
            world: sample,
            rag: rag,
            device: (name: 'w', size: Size(width, 700), text: 1, insets: EdgeInsets.zero));
        await ask(t, 'Everything');
        expect(t.takeException(), isNull);
        expect(find.byType(Image), findsNothing);
        final sideways = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right);
        for (final e in find.byType(RichText).evaluate()) {
          if (e.findAncestorWidgetOfExactType<SingleChildScrollView>()?.scrollDirection == Axis.horizontal) continue;
          final box = e.renderObject! as RenderBox;
          expect(box.localToGlobal(Offset(box.size.width, 0)).dx, lessThanOrEqualTo(width + 0.1));
        }
        expect(sideways, findsWidgets, reason: 'the table scrolls by itself');
        await closeApp(t);
      }
    });
  });

  group('CARD-50: the sync card', () {
    final at = ago(0);
    final states = <(SyncOverview, String, String?)>[
      (const SyncOverview(needsYou: 2, waiting: 3, offline: true, syncing: true, failed: true), '2 items need you', 'Review'),
      (const SyncOverview(waiting: 3, offline: true, syncing: true, failed: true), 'Offline', null),
      (const SyncOverview(waiting: 3, syncing: true, failed: true), 'Syncing', null),
      (const SyncOverview(waiting: 3, failed: true), "Couldn't sync", 'Try again'),
      (SyncOverview(waiting: 3, lastCheckedAt: at), '3 changes waiting', 'Sync now'),
      (const SyncOverview(), 'Not synced yet', 'Sync now'),
      (SyncOverview(lastCheckedAt: at), 'Everything is saved', 'Sync now'),
    ];
    testWidgets('each state and its button; the first that applies wins', (t) async {
      for (final (state, title, action) in states) {
        await pumpApp(t, page: ProfileScreen(user: FakeUser()), world: sample, overrides: [
          syncOverviewProvider.overrideWith((ref) => Stream.value(state)),
        ]);
        expect(find.text(title), findsOneWidget);
        if (state.waiting > 0 && state.needsYou == 0) expect(find.textContaining('3 changes'), findsOneWidget);
        if (state.waiting > 0 || state.needsYou > 0) expect(find.text('Everything is saved'), findsNothing);
        final buttons = find.descendant(of: find.byType(SyncStatusCard), matching: find.byType(TextButton));
        expect(buttons, action == null ? findsNothing : findsOneWidget);
        if (action != null) expect(find.text(action), findsOneWidget);
        await closeApp(t);
      }
    });
  });

  testWidgets('CARD-52: everything on the old Profile can be reached', (t) async {
    channel('flutter.baseflow.com/permissions/methods', (c) => c.method == 'openAppSettings' ? true : 1);
    for (final (row, page) in [
      ('Categories', ManageCategoriesScreen),
      ('Merchant rules', MerchantRulesScreen),
      ('Profit and loss', BusinessPnlScreen),
      ('Customers', CustomersScreen),
      ('Tax', TaxScreen),
      ('Business card', BusinessCardScreen),
    ]) {
      await pumpApp(t, page: ProfileScreen(user: FakeUser()), world: sample, device: tall);
      await tapText(t, row);
      expect(find.byType(page), findsOneWidget, reason: row);
      await closeApp(t);
    }
    await pumpApp(t, page: ProfileScreen(user: FakeUser()), world: sample, device: tall);
    for (final row in ['Bank SMS', 'UPI app payments', 'Export to Excel', 'Download my data', 'Privacy and grievances']) {
      expect(find.text(row).hitTestable(), findsOneWidget, reason: row);
    }
    expect(find.textContaining('Fiscora 1.4.0'), findsOneWidget);

    await tapText(t, 'Sign out');
    expect(find.text('Sign out of Fiscora?'), findsOneWidget);
    await tapText(t, 'Cancel');
    await tapText(t, 'Delete my account');
    expect(find.text('Delete your account?'), findsOneWidget);
    await tapText(t, 'Continue');
    FilledButton last() => t.widget(find.widgetWithText(FilledButton, 'Delete permanently'));
    expect(last().onPressed, isNull);
    await t.enterText(find.byType(TextField), 'delete');
    await t.pump();
    expect(last().onPressed, isNull);
    await t.enterText(find.byType(TextField), 'DELETE');
    await t.pump();
    expect(last().onPressed, isNotNull);
    await tapText(t, 'Cancel');
    await closeApp(t);
  });

  testWidgets('MOB-26: signing out with changes this phone could not send warns first', (t) async {
    await pumpApp(t, page: ProfileScreen(user: FakeUser()), world: sample, device: tall);
    late SyncEngine before;
    await t.runAsync(() async {
      before = SyncEngine.instance;
      SyncEngine.instanceForTesting = SyncEngine.forTesting(
          FakeSyncApiClient()..onPush = ((_, _) async => throw offline()));
      seedExpense('kept');
    });
    await tapText(t, 'Sign out');
    await tapText(t, 'Sign out');
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await t.pump(const Duration(seconds: 7));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await frames(t);
    expect(find.text('Sign out and lose changes?'), findsOneWidget);
    expect(find.textContaining('1 change is not saved'), findsOneWidget);
    await tapText(t, 'Stay signed in');
    expect(outbox(), hasLength(1));
    expect(find.byType(ProfileScreen), findsOneWidget);
    SyncEngine.instanceForTesting = before;
    await closeApp(t);
  });

  testWidgets('CARD-53: a long name, no name, and a broken picture', (t) async {
    const name = 'Venkatasubramanian Krishnamurthy Ramachandran Iyer Subramaniam';
    for (final user in [
      FakeUser(name: name),
      FakeUser(name: name, photo: 'http://test.invalid/broken.png'),
      FakeUser(name: null),
    ]) {
      await pumpApp(t, page: ProfileScreen(user: user), world: sample, device: small);
      final shown = find.text(user.name ?? 'Your account');
      expect(t.renderObject<RenderParagraph>(shown).size.height, lessThan(3 * 22));
      expect(t.renderObject<RenderParagraph>(find.textContaining('@example.com')).size.height, lessThan(24));
      final initial = find.descendant(of: find.byType(CircleAvatar), matching: find.text('V'));
      expect(initial, findsOneWidget);
      expect(t.takeException(), isNull);
      await closeApp(t);
    }
  });

  testWidgets('CARD-06: with a keyboard, focus goes into a sheet and back to its row; the list stays', (t) async {
    await pumpApp(t, page: const ExpensesScreen(initialTab: 1), world: sample, device: usual);
    final list = find.byType(CustomScrollView).last;
    await t.drag(list, const Offset(0, -250));
    await frames(t);
    final row = find.byType(TransactionTile).hitTestable().at(1);
    final id = t.widget<TransactionTile>(row).expense.id;
    final top = t.getTopLeft(row).dy;
    final ink = find.descendant(of: row, matching: find.byType(InkWell)).first;
    final node = Focus.of(t.element(find.descendant(of: ink, matching: find.byType(Text)).first));
    node.requestFocus();
    await t.pump();
    for (final close in [
      () => t.sendKeyEvent(LogicalKeyboardKey.escape),
      () => t.binding.handlePopRoute(),
    ]) {
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await frames(t);
      expect(find.byType(AppSheet), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<AppSheet>(), isNotNull);
      await close();
      await frames(t);
      expect(find.byType(AppSheet), findsNothing);
      expect(FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<TransactionTile>()?.expense.id, id);
      expect(t.getTopLeft(find.byKey(ValueKey('tx-$id'))).dy, closeTo(top, 1));
    }
    await closeApp(t);
  });

  group('ALL-10: with reduced motion', () {
    testWidgets('the highlight, the tabs of Transactions, the add button and a switch are there at once', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pumpApp(t, page: AppShell(user: FakeUser()), world: sample);
      await t.tap(tab('Transactions'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 1));
      expect(highlight(t), moreOrLessEquals(t.getCenter(tab('Transactions')).dx, epsilon: 1));
      final segment = find.descendant(of: find.byType(AppSegmented<int>), matching: find.text('Transactions'));
      if (segment.evaluate().isNotEmpty) await t.tap(segment.first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 1));
      expect(find.byType(TransactionTile).hitTestable(), findsWidgets);
      expect(t.getTopLeft(find.byType(TransactionTile).hitTestable().first).dx, lessThan(40), reason: 'not on its way');
      await closeApp(t);
    });

    testWidgets('the loading placeholder does not pulse', (t) async {
      Future<Set<double>> pulse({required bool still}) async {
        await t.pumpWidget(MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: const Directionality(textDirection: TextDirection.ltr, child: SkeletonList(hero: false)),
        ));
        final seen = <double>{};
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 170));
          final fade = find.byType(FadeTransition);
          if (fade.evaluate().isNotEmpty) seen.add(t.widget<FadeTransition>(fade.first).opacity.value);
        }
        await t.pumpWidget(const SizedBox());
        return seen;
      }

      expect(await pulse(still: true), {1.0});
      expect(await pulse(still: false), hasLength(greaterThan(2)));
    });
  });

  testWidgets('a list that loads at once takes its placeholder away without an error', (t) async {
    await t.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: SkeletonList()));
    await t.pumpWidget(const SizedBox());
    expect(t.takeException(), isNull);
  });

  test('FORM-13: the last EMI of the example loan', () {
    final first = DateTime(2027, 1, 26);
    final loan = Loan(
        id: 'l', type: 'taken', name: 'HDFC', principal: 700000, total: 861694.34, interestRate: 8.5,
        createdAt: day(2026, 12, 28), isEmi: true, emiAmount: 14361.57, tenureMonths: 60,
        emiStartDate: first, emiDayOfMonth: 26);
    expect(loan.schedule, hasLength(60));
    expect(emiDueDate(first, 59), DateTime(2031, 12, 26));
  });

  group('ALL-11: tappable controls are fully round and at their heights', () {
    for (final name in ['transactions', 'home', 'loans', 'profile', 'add_expense', 'manage_categories', 'tx_review']) {
      testWidgets(name, (t) async {
        final item = shown[name]!;
        await pumpApp(t,
            page: item.page?.call(sample),
            sheet: item.sheet == null ? null : (_) => item.sheet!(sample),
            world: sample,
            device: tall);
        await item.then?.call(t);
        for (final e in find.bySubtype<ButtonStyleButton>().evaluate()) {
          final material = find.descendant(of: find.byWidget(e.widget), matching: find.byType(Material)).first;
          final m = t.widget<Material>(material);
          if (m.shape is CircleBorder) continue;
          expect(m.shape, isA<StadiumBorder>(), reason: '${e.widget}');
          expect(t.getSize(material).height, anyOf(32, 36, 44), reason: '${e.widget} ${find.descendant(of: find.byWidget(e.widget), matching: find.byType(Text)).evaluate()}');
        }
        for (final (type, height) in [(AppChip, 32.0), (AppSegmented<int>, 36.0)]) {
          for (final e in find.byType(type).evaluate()) {
            final boxes = [
              for (final d in find.descendant(of: find.byWidget(e.widget), matching: find.byWidgetPredicate(
                  (w) => w is Material && w.shape != null || w is DecoratedBox || w is Container && w.decoration != null)).evaluate())
                (d.renderObject! as RenderBox).size.height,
            ];
            expect(boxes, contains(height), reason: '$type $boxes');
          }
        }
        await closeApp(t);
      });
    }
  });
}

class _Categories extends Fake implements ICategoryRepository {
  final saved = <Category>[];
  @override
  Future<void> saveCategory(Category category) async => saved.add(category);
}

class _LongAnswer extends FakeRag {
  static final _answer = [
    'word ' * 5000,
    '| ${[for (var c = 0; c < 8; c++) 'Column $c'].join(' | ')} |',
    '|${'---|' * 8}',
    for (var r = 0; r < 60; r++) '| ${[for (var c = 0; c < 8; c++) 'Cell $r.$c'].join(' | ')} |',
    '',
    '```',
    'x' * 400,
    '```',
    '',
    '<iframe src="https://example.com"></iframe><script>alert(1)</script>',
    '![p](https://example.com/p.png) [link](javascript:alert(1))',
    'n' * 300,
  ].join('\n');

  @override
  Future<RagResponse> askQuestion(String question, {String? conversationId}) async =>
      RagResponse(answer: _answer, sources: const [], grounded: true, conversationId: 'c');
}
