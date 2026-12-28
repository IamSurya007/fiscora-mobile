import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_text_styles.dart';
import '../constants/app_theme.dart';
import 'app_row.dart';

/// Two or three choices side by side: a 36 high track with a white part that
/// slides to the choice. The tap area is 44.
class AppSegmented<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onChanged;
  const AppSegmented({super.key, required this.options, required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final index = options.indexWhere((o) => o.$1 == selected);
    final n = options.length;
    return SizedBox(
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.all(2),
            decoration: const ShapeDecoration(color: AppColors.borderLight, shape: StadiumBorder()),
            child: index < 0
                ? null
                : AnimatedAlign(
                    duration: motion(context, AppMotion.page),
                    curve: AppMotion.curve,
                    alignment: Alignment(n == 1 ? 0 : -1 + 2 * index / (n - 1), 0),
                    child: FractionallySizedBox(
                      widthFactor: 1 / n,
                      heightFactor: 1,
                      child: const DecoratedBox(
                        decoration: ShapeDecoration(color: AppColors.cardSurface, shape: StadiumBorder()),
                      ),
                    ),
                  ),
          ),
          Row(
            children: [
              for (final (value, label) in options)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: value == selected,
                    inMutuallyExclusiveGroup: true,
                    label: label,
                    excludeSemantics: true,
                    onTap: () => onChanged(value),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(value),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              style: AppTextStyles.labelMedium.copyWith(
                                color: value == selected ? AppColors.primaryNavy : AppColors.textSecondary,
                                fontWeight: value == selected ? FontWeight.w600 : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 32 high, in a 44 high tap area. White on the page, grey on a card.
class AppChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool onCard;
  final IconData? icon;

  /// Shows a small arrow: the chip opens a list.
  final bool opensList;

  /// Adds a clear button at the end.
  final VoidCallback? onClear;

  /// For a screen reader, when the label alone does not say enough.
  final String? spoken;

  const AppChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onCard = false,
    this.icon,
    this.opensList = false,
    this.onClear,
    this.spoken,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.white : AppColors.primaryNavy;
    final secondary = selected ? Colors.white : AppColors.textSecondary;
    return SizedBox(
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            top: 6,
            bottom: 6,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: const StadiumBorder(),
                color: selected ? AppColors.primaryNavy : (onCard ? AppColors.inputFill : AppColors.cardSurface),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: _tap(
                  label: spoken ?? label,
                  onTap: onTap,
                  child: Container(
                    height: 44,
                    constraints: const BoxConstraints(minWidth: 44),
                    padding: EdgeInsets.only(left: 12, right: onClear != null ? 0 : (opensList ? 8 : 12)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (icon != null) ...[Icon(icon, size: 14, color: secondary), const SizedBox(width: 6)],
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.labelMedium.copyWith(color: color),
                          ),
                        ),
                        if (opensList && onClear == null) ...[
                          const SizedBox(width: 2),
                          Icon(Icons.expand_more_outlined, size: 16, color: secondary),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (onClear != null)
                _tap(
                  label: 'Clear $label',
                  onTap: onClear!,
                  child: SizedBox(width: 44, height: 44, child: Icon(Icons.close_outlined, size: 16, color: color)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tap({required String label, required VoidCallback onTap, required Widget child}) => Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
      );
}

/// The save button of a sheet. While [busy] it is disabled and shows a spinner
/// beside its label.
class SaveButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  const SaveButton({super.key, required this.label, required this.onPressed, this.busy = false});

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: busy ? null : onPressed,
        style: sheetButton,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) ...[
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
              const SizedBox(width: 8),
            ],
            Flexible(child: Text(busy ? 'Saving' : label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
      );
}

/// The buttons at the foot of a detail sheet, 44 high: one main button, then
/// the quieter ones. With large text the main one gets a line of its own.
class SheetActions extends StatelessWidget {
  final Widget main;
  final Widget? second;
  final Widget? danger;
  const SheetActions({super.key, required this.main, this.second, this.danger});

  @override
  Widget build(BuildContext context) {
    final rest = [
      if (second != null) Expanded(child: second!),
      if (danger != null) danger!,
    ];
    if (rest.length == 2 && isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [main, const SizedBox(height: 4), Row(children: [rest.first, const SizedBox(width: 8), rest.last])],
      );
    }
    return Row(
      children: [
        Expanded(flex: 3, child: main),
        for (final w in rest) ...[const SizedBox(width: 8), w is Expanded ? Expanded(flex: 2, child: w.child) : w],
      ],
    );
  }
}

/// White, fully round search field, 40 high.
class SearchField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  /// Grey instead of white, for use on a sheet.
  final bool onCard;
  const SearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.onCard = false,
  });

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    OutlineInputBorder border([Color? c]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(22),
          borderSide: c == null ? BorderSide.none : BorderSide(color: c, width: 2),
        );
    // The field looks 40 high; the area around it that opens it is 44.
    final field = TextField(
      controller: controller,
      focusNode: _focus,
      onChanged: widget.onChanged,
      textInputAction: TextInputAction.search,
      style: AppTextStyles.bodyMedium,
      decoration: InputDecoration(
        hintText: widget.hint,
        fillColor: widget.onCard ? AppColors.inputFill : AppColors.cardSurface,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        prefixIcon: const Icon(Icons.search_outlined, size: 18, color: AppColors.textSecondary),
        prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
        suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 40),
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => controller.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_outlined, size: 18, color: AppColors.textSecondary),
                  style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(44, 40))),
                  onPressed: () {
                    controller.clear();
                    widget.onChanged('');
                  },
                ),
        ),
        border: border(),
        enabledBorder: border(),
        focusedBorder: border(AppColors.linkText),
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _focus.requestFocus,
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: field),
    );
  }
}
