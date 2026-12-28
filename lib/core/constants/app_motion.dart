import 'package:flutter/widgets.dart';

/// Durations and curve from design/DESIGN.md 3.7. Wrap a duration in
/// [motion] so nothing slides or scales with reduced motion on.
class AppMotion {
  AppMotion._();

  static const Duration press = Duration(milliseconds: 120);
  static const Duration page = Duration(milliseconds: 200);
  static const Duration nav = Duration(milliseconds: 280);
  static const Curve curve = Cubic(.2, 0, 0, 1);
}

Duration motion(BuildContext context, Duration duration) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
