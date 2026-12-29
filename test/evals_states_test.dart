import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show Tristate;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/app_shell.dart';
import 'package:fiscora/core/constants/app_colors.dart';
import 'package:fiscora/core/repositories/isar_account_repository.dart';
import 'package:fiscora/core/repositories/isar_expense_repository.dart';
import 'package:fiscora/core/services/sms_import_service.dart';
import 'package:fiscora/core/services/sms_parser_service.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/features/bills/upcoming_bills_screen.dart';
import 'package:fiscora/features/business/business_pnl_screen.dart';
import 'package:fiscora/features/business_card/business_card_screen.dart';
import 'package:fiscora/features/customers/customers_screen.dart';
import 'package:fiscora/features/insights/month_review_screen.dart';
import 'package:fiscora/features/tax/tax_screen.dart';

import 'core/sync/sync_test_fakes.dart';
import 'support/app_harness.dart';
import 'support/form_steps.dart';
import 'support/screens.dart';
import 'test_isar.dart';

/// Every screen when a read fails, with nothing recorded and no network, and
/// what is said about its state.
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

  final raw = RegExp('Exception|StateError|Bad state|secret|Dio|null|NaN|Infinity');
  Future<Never> broken() async => throw StateError('Exception: secret detail');
  final offlineReads = [
    monthReviewProvider.overrideWith((ref, month) => broken()),
    upcomingBillsProvider.overrideWith((ref) => broken()),
    partiesProvider.overrideWith((ref) => broken()),
    businessPnlProvider.overrideWith((ref, month) => broken()),
    taxSummaryProvider.overrideWith((ref, fy) => broken()),
    businessCardProvider.overrideWith((ref) => broken()),
  ];

  group('MOB-11: what comes from the server cannot be read', () {
    for (final name in ['month_review', 'upcoming_bills', 'customers', 'business_pnl', 'tax_helper', 'business_card']) {
      testWidgets(name, (t) async {
        await pumpApp(t, page: shown[name]!.page!(sample), world: sample, device: tall, overrides: offlineReads);
        expect(find.text('Try again'), findsWidgets);
        expect(find.textContaining(raw), findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await closeApp(t);
      });
    }
  });

  group('MOB-12: a fresh install without a network', () {
    for (final MapEntry(key: name, value: item) in shown.entries) {
      if (item.page == null || const {'account_detail', 'card_detail', 'transactions_undo', 'chat_answer', 'splash'}.contains(name)) {
        continue;
      }
      testWidgets(name, (t) async {
        await pumpApp(t, page: item.page!(const World()), world: const World(), device: usual, overrides: offlineReads);
        if (!name.endsWith('_midway')) await item.then?.call(t);
        await t.pump(const Duration(seconds: 5));
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.textContaining(raw), findsNothing);
        expect(find.byType(Text), findsWidgets);
        await closeApp(t);
      });
    }
  });

  testWidgets('MOB-22: the open tab, an open row and a switch say their state', (t) async {
    final handle = t.ensureSemantics();
    await pumpApp(t, page: AppShell(user: FakeUser()), world: sample, device: usual);
    SemanticsNode tab(String name) => t.getSemantics(find.bySemanticsLabel(RegExp('^$name')).last);
    bool on(String name) => tab(name).flagsCollection.isSelected == Tristate.isTrue;
    expect([for (final n in ['Home', 'Transactions', 'Loans', 'Invest']) on(n)], [true, false, false, false]);
    await t.tap(find.text('Loans').last);
    await frames(t);
    expect([for (final n in ['Home', 'Loans']) on(n)], [false, true]);
    await closeApp(t);

    await pumpApp(t, sheet: (_) => shown['add_expense']!.sheet!(sample), world: sample, device: tall);
    Tristate open() => t.getSemantics(find.bySemanticsLabel(RegExp('More details'))).flagsCollection.isExpanded;
    expect(open(), Tristate.isFalse);
    await tapText(t, 'More details');
    expect(open(), Tristate.isTrue);
    handle.dispose();
    await closeApp(t);
  });

  test('ALL-06: icons and field borders stand out from what is behind them', () {
    double ratio(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (max(x, y) + 0.05) / (min(x, y) + 0.05);
    }

    for (final surface in [AppColors.cardSurface, AppColors.pageBackground]) {
      for (final c in [AppColors.primaryNavy, AppColors.textSecondary, AppColors.fieldBorder, AppColors.linkText, AppColors.warningText, AppColors.expenseRed]) {
        expect(ratio(c, surface), greaterThanOrEqualTo(3), reason: '$c on $surface');
      }
    }
  });

  for (final MapEntry(key: name, value: item) in shown.entries) {
    if (item.only == dense) continue;
    testWidgets('ALL-06: icon colours, $name', (t) async {
      await pumpApp(t,
          page: item.page?.call(sample),
          sheet: item.sheet == null ? null : (_) => item.sheet!(sample),
          world: sample,
          device: tall);
      await item.then?.call(t);
      final light = {
        for (final r in t.widgetList<RichText>(find.byType(RichText)))
          if (r.text.style?.fontFamily == 'MaterialIcons') r.text.style?.color,
      }.intersection({AppColors.accent, AppColors.inactiveNavIcon, AppColors.borderLight});
      expect(light, isEmpty);
      await closeApp(t);
    });
  }

  testWidgets('ALL-03: the chart says no amount under a finger while amounts are hidden', (t) async {
    for (final hidden in [true, false]) {
      await pumpApp(t, page: shown['net_worth']!.page!(sample), world: sample, device: tall, hidden: hidden);
      for (final c in t.widgetList<LineChart>(find.byType(LineChart))) {
        if (hidden) expect(c.data.lineTouchData.enabled, isFalse);
      }
      await closeApp(t);
    }
    // Everything else goes through moneyProvider, which hides.
    final direct = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && f.readAsStringSync().contains('formatInr('))
          f.uri.pathSegments.last,
    ]..sort();
    expect(direct, ['amount_privacy.dart', 'conflict_changes.dart', 'money.dart', 'net_worth_sparkline.dart']);
  });

  test('MOB-28: scanning again offers and saves nothing twice', () async {
    ParsedSms sms(int i) => ParsedSms(
        amount: 100.0 + i, merchant: 'Shop $i', account: 'HDFC Bank (xx1234)', bankName: 'HDFC Bank', isDebit: true,
        date: ago(1).subtract(Duration(minutes: 10 * i)), body: 'message $i');
    final messages = [for (var i = 0; i < 200; i++) sms(i)];
    final importer = SmsImportService(IsarExpenseRepository(), IsarAccountRepository());
    for (final m in await importer.filterNew(messages)) {
      await importer.import(m, note: 'Imported from SMS');
    }
    Future<int> saved() async => (await IsarExpenseRepository().getAllExpenseIds()).length;
    expect(await saved(), 200);
    expect(await importer.filterNew(messages), isEmpty);
    for (final m in messages.take(20)) {
      expect(await importer.import(m, note: 'Imported from SMS'), isNull);
    }
    expect(await saved(), 200);
    expect(await importer.filterNew([...messages, sms(200)]), hasLength(1), reason: 'a new one is still found');
  });

  test('the repayment dates on the wire are the days shown, in any time zone', () {
    expect(jsonEncode([for (final h in [0, 9, 23]) dayText(day(2026, 12, 28, h))]),
        '["2026-12-28","2026-12-28","2026-12-28"]');
  });
}
