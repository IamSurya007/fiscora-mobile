import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/utils/dates.dart';
import 'package:fiscora/core/widgets/app_fields.dart';

import 'app_harness.dart';
import 'memory_repos.dart';

/// Opens a sheet whose saves land in the returned [Memory].
Future<Memory> openSheet(WidgetTester t, Widget sheet, {World? world, bool hidden = false}) async {
  final m = Memory(world ?? sample);
  await pumpApp(t, sheet: (_) => sheet, world: world ?? sample, records: m.overrides, hidden: hidden, device: usual);
  return m;
}

Future<void> tapText(WidgetTester t, String text) async {
  final f = find.text(text).last;
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await frames(t);
}

Finder amountField() => find.descendant(of: find.byType(AmountField), matching: find.byType(TextField));
Finder fieldNamed(String label) => find.descendant(
      of: find.byWidgetPredicate((w) => w is AppTextField && w.label.startsWith(label)),
      matching: find.byType(TextField),
    );

/// Fonts, channels and the fixed clock.
void setUpForms() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    mockChannels();
  });
  setUp(() => clockForTesting = () => testNow);
  tearDown(() => clockForTesting = DateTime.now);
}
