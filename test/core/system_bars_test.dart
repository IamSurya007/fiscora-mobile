import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fiscora/core/constants/app_theme.dart';
import 'package:fiscora/core/widgets/system_bars.dart';

void main() {
  testWidgets('status bar icons turn dark again after leaving a screen with a dark header', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      theme: buildAppTheme(),
      builder: (context, child) => DefaultSystemBars(child: child!),
      home: const Scaffold(body: SafeArea(child: Text('No app bar'))),
    ));
    await tester.pumpAndSettle();
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.dark);

    nav.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(appBar: AppBar(systemOverlayStyle: barsOnDark)),
    ));
    await tester.pumpAndSettle();
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.light);

    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.dark);
  });
}
