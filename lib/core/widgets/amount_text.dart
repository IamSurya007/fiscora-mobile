import 'package:flutter/material.dart';

/// A money amount on one line. It shrinks to fit instead of wrapping its last
/// digits onto a second line or overflowing next to other content.
class AmountText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final Alignment alignment;

  const AmountText(this.text, {super.key, this.style, this.alignment = Alignment.centerLeft});

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(text, style: style, maxLines: 1, softWrap: false),
    );
  }
}
