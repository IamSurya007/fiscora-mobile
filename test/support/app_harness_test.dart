import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_harness.dart';

/// The layout tests are worth nothing if they miss an overflow.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    mockChannels();
  });

  testWidgets('an overflow is noticed', (t) async {
    final seen = <String>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (d) => seen.add(d.exceptionAsString());
    await pumpApp(t, page: const Scaffold(body: Row(children: [SizedBox(width: 361, height: 10)])), device: usual);
    await closeApp(t);
    FlutterError.onError = previous;
    expect(seen.where((s) => s.contains('overflowed')), isNotEmpty);
  });
}
