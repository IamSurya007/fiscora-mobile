import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/constants/app_theme.dart';

import 'core/sync/isar_database.dart';
import 'splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();

  // Initialize offline-first Isar database
  await IsarDatabase.init();

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );
  runApp(const ProviderScope(child: FiscoraApp()));
}

class FiscoraApp extends StatelessWidget {
  const FiscoraApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Inter is declared as a bundled asset font in pubspec.yaml —
    // no network call required, works fully offline.
    return MaterialApp(
      title: 'Fiscora',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      // Very large system text still gets bigger, up to what the layouts fit.
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: maxTextScale,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const AuthGate(),
    );
  }
}
