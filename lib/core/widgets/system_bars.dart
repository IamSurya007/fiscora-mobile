import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Dark status and navigation bar icons, for the app's light screens.
const barsOnLight = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.dark,
);

/// White icons, for a full-screen dark page (wrap it in an [AnnotatedRegion]).
const barsOnDark = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
);

/// Wraps every route. A screen that sets its own bar style only does so while
/// it is visible: without a default here, white icons set by a dark header
/// stayed after leaving it, because most screens have no AppBar to reset them.
class DefaultSystemBars extends StatelessWidget {
  final Widget child;
  const DefaultSystemBars({super.key, required this.child});

  @override
  Widget build(BuildContext context) =>
      AnnotatedRegion<SystemUiOverlayStyle>(value: barsOnLight, child: child);
}
