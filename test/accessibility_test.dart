import 'dart:io';
import 'dart:math';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/constants/app_colors.dart';
import 'package:fiscora/core/sync/sync_engine.dart';
import 'package:fiscora/core/utils/dates.dart';

import 'core/sync/sync_test_fakes.dart';
import 'support/app_harness.dart';
import 'support/screens.dart';
import 'test_isar.dart';

/// MOB-04, MOB-22, CARD-04 and ALL-06 on every screen and sheet: tap areas of
/// 44 or more, a name for everything that can be tapped, readable contrast.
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

  /// Everything that can be tapped and is too small, or has no name.
  List<String> problems(WidgetTester t) {
    final found = <String>[];
    void visit(SemanticsNode n) {
      final d = n.getSemanticsData();
      if (!d.flagsCollection.isHidden && !n.isMergedIntoParent) {
        final tappable = d.hasAction(SemanticsAction.tap) || d.hasAction(SemanticsAction.longPress);
        final name = [d.label, d.value, d.tooltip, d.hint].firstWhere((s) => s.isNotEmpty, orElse: () => '');
        if (tappable && !d.flagsCollection.isTextField) {
          if (name.isEmpty) found.add('no name: ${n.rect}');
          final size = n.rect.size;
          if (size.width < 43.99 || size.height < 43.99) {
            found.add('small: ${name.split('\n').first} ${size.width.toStringAsFixed(1)}x${size.height.toStringAsFixed(1)}');
          }
        }
        if (d.flagsCollection.isTextField && name.isEmpty) found.add('field without a name');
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
    final world = item.only ?? sample;
    testWidgets('$name: tap areas, names and text colours', (t) async {
      final handle = t.ensureSemantics();
      await pumpApp(
        t,
        page: item.page?.call(world),
        sheet: item.sheet == null ? null : (_) => item.sheet!(world),
        device: const (name: 'tall', size: Size(360, 3000), text: 1, insets: EdgeInsets.zero),
        world: world,
      );
      await item.then?.call(t);
      final found = problems(t);
      final colours = {
        for (final r in t.widgetList<RichText>(find.byType(RichText)))
          if (r.text is TextSpan && r.text.style?.fontFamily != 'MaterialIcons') r.text.style?.color,
      };
      handle.dispose();
      await closeApp(t);
      expect(found, isEmpty);
      // These two are too light for text (DESIGN 3.1).
      expect(colours, isNot(contains(AppColors.mutedText)));
      expect(colours, isNot(contains(AppColors.accent)));
    });
  }

  test('ALL-06: every text colour is readable on every surface it is used on', () {
    double ratio(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (max(x, y) + 0.05) / (min(x, y) + 0.05);
    }

    for (final text in [
      AppColors.primaryNavy,
      AppColors.textSecondary,
      AppColors.linkText,
      AppColors.warningText,
      AppColors.expenseRed,
      AppColors.incomeGreen,
    ]) {
      for (final surface in [AppColors.cardSurface, AppColors.pageBackground, AppColors.inputFill]) {
        expect(ratio(text, surface), greaterThanOrEqualTo(4.5), reason: '$text on $surface');
      }
    }
  });
}
