import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/services/amount_privacy.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/amount_text.dart';
import 'package:fiscora/core/widgets/section_card.dart';

import 'core/sync/sync_test_fakes.dart';
import 'support/app_harness.dart';
import 'support/screens.dart';
import 'test_isar.dart';

/// ALL-03, ALL-04, MOB-08 and CARD-03: with amounts hidden, no screen or sheet
/// shows one or tells it to a screen reader. Fields being edited may.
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

  // A rupee sign with a digit, or a number with paise or grouping even without
  // the sign. Interest rates stay visible.
  final leak = RegExp(r'(?:₹|Rs\.?)\s*[-+]?\d|\d,\d{2,3}\b|\d\.\d{2}\b(?!%)');

  // What the app itself says about limits and examples, not the user's money.
  const allowed = {'₹0'};

  Set<String> leaks(WidgetTester t, {required bool spoken}) {
    final found = <String>{};
    void look(String? s) {
      if (s != null && leak.hasMatch(s) && !allowed.contains(s)) found.add(s);
    }

    if (!spoken) {
      for (final e in find.byType(RichText).evaluate()) {
        if (e.findAncestorWidgetOfExactType<TextField>() != null) continue;
        look((e.widget as RichText).text.toPlainText(includeSemanticsLabels: false));
      }
      return found;
    }
    void visit(SemanticsNode n) {
      final d = n.getSemanticsData();
      if (!d.flagsCollection.isTextField) {
        for (final s in [d.label, d.value, d.hint, d.tooltip]) {
          look(s);
        }
        for (final s in [d.label, d.value]) {
          if (s.contains('••')) found.add('dots are read out: $s');
        }
      }
      n.visitChildren((c) {
        visit(c);
        return true;
      });
    }

    visit(t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
    return found;
  }

  for (final MapEntry(key: name, value: item) in shown.entries) {
    for (final (set, world) in [('sample', sample), ('dense', dense)]) {
      if (item.only != null && item.only != world) continue;
      testWidgets('hidden: $set $name', (t) async {
        final handle = t.ensureSemantics();
        await pumpApp(
          t,
          page: item.page?.call(world),
          sheet: item.sheet == null ? null : (_) => item.sheet!(world),
          device: tall,
          world: world,
          hidden: true,
        );
        await item.then?.call(t);
        final seen = leaks(t, spoken: false);
        final heard = leaks(t, spoken: true);
        await saveShot(t, 'hidden $set $name');
        handle.dispose();
        await closeApp(t);
        expect(seen, isEmpty, reason: 'on the screen');
        expect(heard, isEmpty, reason: 'to a screen reader');
      });
    }
  }

  testWidgets('the check itself notices an amount', (t) async {
    final handle = t.ensureSemantics();
    await pumpApp(t, page: const Scaffold(body: Column(children: [Text('₹1,250'), Text('1,23,456.50')])));
    expect(leaks(t, spoken: false), hasLength(2));
    expect(leaks(t, spoken: true), isNotEmpty);
    handle.dispose();
    await closeApp(t);
  });

  testWidgets('a hidden amount is said in words, and money bars are empty', (t) async {
    final handle = t.ensureSemantics();
    await pumpApp(t, page: const Scaffold(body: Column(children: [AmountText(amountMask), ShareBar(null)])));
    expect(find.bySemanticsLabel('Amount hidden'), findsOneWidget);
    handle.dispose();
    await closeApp(t);
  });

  test('amounts inside free text are masked', () {
    for (final text in ['₹1,250', '₹ 12.50', 'Rs. 500', 'INR 1,00,000.75', '-₹500']) {
      expect(leak.hasMatch(maskAmountsIn(true, 'paid $text today')), isFalse, reason: text);
    }
  });
}
