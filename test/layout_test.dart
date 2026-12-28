import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/utils/dates.dart';

import 'core/sync/sync_test_fakes.dart';
import 'support/app_harness.dart';
import 'support/screens.dart';
import 'test_isar.dart';

/// Renders every screen and sheet on small phones, with larger system text and
/// with a status bar, with long names and big amounts. Any overflow or other
/// error fails the test.
///
/// Set SCREENSHOT_DIR to also write a PNG of each.
void main() {
  /// MOB-01: amounts that end in "...", which could be read as another amount.
  Iterable<String> cutAmounts(WidgetTester t) => t
      .renderObjectList<RenderParagraph>(find.byType(RichText))
      .where((p) => p.didExceedMaxLines && p.text.toPlainText().contains('₹'))
      .map((p) => 'cut: ${p.text.toPlainText()}');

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

  // The design's own data on the usual phone, for comparing with its pictures,
  // and the hard data on every device.
  for (final (set, world, devices) in [
    ('sample', sample, [usual, large]),
    ('dense', dense, [small, usual, large, notch, hardest, wide]),
  ]) {
    for (final MapEntry(key: name, value: item) in shown.entries) {
      if (item.only != null && item.only != world) continue;
      for (final device in devices) {
        final label = '$set $name ${device.name}';
        testWidgets(label, (tester) async {
          final problems = <String>{};
          final previous = FlutterError.onError;
          FlutterError.onError = (d) => problems.add('${d.exceptionAsString().split('\n').first}'
              ' @ ${d.informationCollector == null ? '' : d.informationCollector!().map((n) => n.toString()).firstWhere((s) => s.contains('file:'), orElse: () => '').split('lib/').last.trim()}');
          try {
            await pumpApp(
              tester,
              page: item.page?.call(world),
              sheet: item.sheet == null ? null : (_) => item.sheet!(world),
              device: device,
              world: world,
            );
            await item.then?.call(tester);
            problems.addAll(cutAmounts(tester));
            await saveShot(tester, label);

            // Scroll through so everything below the fold is laid out too.
            final scrollable = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
            if (scrollable.evaluate().isNotEmpty) {
              final target = item.sheet == null ? scrollable.first : scrollable.last;
              for (var i = 0; i < 8; i++) {
                await tester.drag(target, const Offset(0, -400), warnIfMissed: false);
                await tester.pump(const Duration(milliseconds: 100));
              }
              await frames(tester, 3);
              problems.addAll(cutAmounts(tester));
              await saveShot(tester, '$label end');
            }
            await closeApp(tester);
          } finally {
            FlutterError.onError = previous;
          }
          expect(problems, isEmpty);
        });
      }
    }
  }
}
