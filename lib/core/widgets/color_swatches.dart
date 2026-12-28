import 'package:flutter/material.dart';

import '../constants/app_colors.dart';

/// Round colour choices with a check on the selected one.
class ColorSwatches extends StatelessWidget {
  final List<int> colors;

  /// Spoken names, in the order of [colors].
  final List<String> names;
  final int selected;
  final ValueChanged<int> onChanged;

  const ColorSwatches({
    super.key,
    required this.colors,
    required this.names,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // 44 to tap at least, in lines of the same length.
      final fits = (box.maxWidth / 44).floor();
      final lines = (colors.length / fits).ceil();
      final perLine = (colors.length / lines).ceil();
      final size = (box.maxWidth / perLine).clamp(44.0, 48.0);
      return Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: size * perLine,
          child: Wrap(
            children: [
              for (final (i, value) in colors.indexed)
                Semantics(
                  button: true,
                  selected: value == selected,
                  inMutuallyExclusiveGroup: true,
                  label: i < names.length ? names[i] : 'Colour ${i + 1}',
                  excludeSemantics: true,
                  onTap: () => onChanged(value),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(value),
                    child: SizedBox(
                      width: size,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(color: Color(value), shape: BoxShape.circle),
                          child: value == selected
                              ? Icon(
                                  Icons.check_outlined,
                                  size: 18,
                                  color: Color(value).computeLuminance() > 0.35 ? AppColors.primaryNavy : Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
