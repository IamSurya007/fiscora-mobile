import 'package:flutter/material.dart';

import '../services/amount_privacy.dart';

/// Text that may hold a masked amount: a screen reader says "Amount hidden"
/// instead of reading the dots.
class PrivateText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextAlign? textAlign;

  const PrivateText(this.text, {super.key, this.style, this.maxLines, this.textAlign});

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: style,
        maxLines: maxLines,
        textAlign: textAlign,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
        semanticsLabel: spokenAmounts(text),
      );
}

/// A money amount on one line. It shrinks to fit instead of wrapping its last
/// digits onto a second line or being cut off.
class AmountText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final Alignment alignment;

  const AmountText(this.text, {super.key, this.style, this.alignment = Alignment.centerLeft});

  /// How far an amount may shrink before it has to move to its own line.
  static const double minScale = 0.7;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(text, style: style, maxLines: 1, softWrap: false, semanticsLabel: spokenAmounts(text)),
    );
  }
}

/// Width [text] needs on one line at the current text size.
double textWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
