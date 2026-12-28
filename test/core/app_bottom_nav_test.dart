import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/widgets/app_bottom_nav.dart';

void main() {
  testWidgets('the highlight slides to the tapped tab instead of jumping', (tester) async {
    var index = 0;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          bottomNavigationBar: AppBottomNav(currentIndex: index, onTap: (i) => setState(() => index = i)),
        ),
      ),
    ));
    double x() => tester.getCenter(find.descendant(
        of: find.byKey(const ValueKey('nav-highlight')), matching: find.byType(DecoratedBox))).dx;
    final start = x();

    await tester.tap(find.text('Invest'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final midway = x();
    await tester.pumpAndSettle();

    expect(index, 3);
    expect(midway, greaterThan(start));
    expect(midway, lessThan(x()));
    expect(x(), moreOrLessEquals(tester.getCenter(find.text('Invest')).dx, epsilon: 1));
  });

  testWidgets('MOB-05: 54 high, fully round, icons 25, 16 from the sides (10 on narrow phones)', (tester) async {
    for (final (width, side) in [(360.0, 16.0), (320.0, 10.0)]) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = Size(width, 700);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(bottomNavigationBar: AppBottomNav(currentIndex: 0, onTap: (_) {}))));
      final bar = find.descendant(of: find.byType(AppBottomNav), matching: find.byType(Container)).first;
      expect(tester.getSize(bar), Size(width - 2 * side, 54));
      expect(tester.widget<Container>(bar).decoration,
          isA<BoxDecoration>().having((d) => d.borderRadius, 'radius', BorderRadius.circular(27)));
      expect(tester.getSize(find.byIcon(Icons.home_outlined)), const Size.square(25));
    }
  });

  testWidgets('ALL-10: with reduced motion the highlight moves at once', (tester) async {
    var index = 0;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          bottomNavigationBar: AppBottomNav(currentIndex: index, onTap: (i) => setState(() => index = i)),
        ),
      ),
    ));
    await tester.tap(find.text('Invest'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(
      tester.getCenter(find.descendant(
          of: find.byKey(const ValueKey('nav-highlight')), matching: find.byType(DecoratedBox))).dx,
      moreOrLessEquals(tester.getCenter(find.text('Invest')).dx, epsilon: 1),
    );
  });
}
