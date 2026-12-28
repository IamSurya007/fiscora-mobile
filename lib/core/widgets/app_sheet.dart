import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text_styles.dart';
import 'app_dialogs.dart';
import 'app_row.dart';

/// Opens an [AppSheet] from the bottom of the screen.
Future<T?> showAppSheet<T>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // AppSheet drags itself: the built-in drag closes without asking about
      // unsaved changes.
      enableDrag: false,
      backgroundColor: Colors.transparent,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: AppMotion.page, reverseDuration: AppMotion.page, curve: AppMotion.curve),
      builder: builder,
    );

/// White sheet with a handle, a title, a scrolling body and a footer that
/// stays above the keyboard.
class AppSheet extends StatefulWidget {
  final String title;

  /// Beside the title of a detail sheet, e.g. the category icon.
  final Widget? leading;

  /// Under the title, e.g. the date.
  final String? subtitle;
  final Widget? titleAction;

  /// Shows a back arrow, and the back gesture goes back instead of closing.
  final VoidCallback? onBack;
  final Widget child;

  /// Usually a SaveButton.
  final Widget? footer;

  /// When it returns true, closing asks "Discard changes?" first.
  final bool Function()? isDirty;

  /// While something is being saved the sheet cannot be closed.
  final bool busy;

  /// False when [child] scrolls itself; it then gets all the height there is.
  final bool scrolls;
  final EdgeInsets padding;

  const AppSheet({
    super.key,
    required this.title,
    required this.child,
    this.leading,
    this.subtitle,
    this.titleAction,
    this.onBack,
    this.footer,
    this.isDirty,
    this.busy = false,
    this.scrolls = true,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 16),
  });

  @override
  State<AppSheet> createState() => _AppSheetState();
}

class _AppSheetState extends State<AppSheet> {
  double _drag = 0;
  bool _asking = false;

  Future<void> _close() async {
    if (_asking || widget.busy) return;
    if (widget.isDirty?.call() ?? false) {
      _asking = true;
      final discard = await confirmDialog(
        context,
        title: 'Discard changes?',
        message: 'What you entered here has not been saved.',
        confirmLabel: 'Discard',
        cancelLabel: 'Keep editing',
      );
      _asking = false;
      if (!discard) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _dragEnd(DragEndDetails d) {
    final close = _drag > 100 || (d.primaryVelocity ?? 0) > 700;
    setState(() => _drag = 0);
    if (close) _close();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final system = MediaQuery.viewPaddingOf(context).bottom;
    final body = widget.scrolls
        ? Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: widget.padding,
              child: widget.child,
            ),
          )
        : Expanded(child: widget.child);

    return PopScope(
      canPop: widget.isDirty == null && widget.onBack == null && !widget.busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        widget.onBack != null ? widget.onBack!() : _close();
      },
      child: GestureDetector(
        onVerticalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dy).clamp(0, 600)),
        onVerticalDragEnd: _dragEnd,
        onVerticalDragCancel: () => setState(() => _drag = 0),
        child: Transform.translate(
          offset: Offset(0, _drag),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: AppSpacing.maxSheetWidth,
              maxHeight: MediaQuery.sizeOf(context).height * (keyboard > 0 ? 0.96 : 0.9),
            ),
            child: Material(
              color: AppColors.cardSurface,
              clipBehavior: Clip.antiAlias,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(AppSpacing.sheetRadius)),
              child: Padding(
                padding: EdgeInsets.only(bottom: keyboard > 0 ? keyboard : system),
                child: Column(
                  mainAxisSize: widget.scrolls ? MainAxisSize.min : MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Only a hint that the sheet can be dragged; Close is a button.
                    SizedBox(
                      height: 20,
                      child: Center(
                        child: Container(
                          width: 32,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.inactiveNavIcon,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Padding(
                        padding: EdgeInsets.only(left: widget.onBack == null ? 16 : 4, right: 4),
                        child: Row(
                          children: [
                            if (widget.onBack != null)
                              IconButton(tooltip: 'Back', icon: const Icon(Icons.arrow_back_outlined), onPressed: widget.onBack),
                            if (widget.leading != null) ...[widget.leading!, const SizedBox(width: AppSpacing.gap)],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Semantics(header: true, child: Text(widget.title, style: AppTextStyles.h2)),
                                  if (widget.subtitle != null) Text(widget.subtitle!, style: AppTextStyles.caption),
                                ],
                              ),
                            ),
                            if (widget.titleAction != null) widget.titleAction!,
                            IconButton(
                              tooltip: 'Close',
                              icon: const Icon(Icons.close_outlined, size: 20, color: AppColors.textSecondary),
                              onPressed: widget.busy ? null : _close,
                            ),
                          ],
                        ),
                      ),
                    ),
                    body,
                    if (widget.footer != null)
                      Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: widget.footer),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of an [pickOption] sheet.
class PickOption<T> {
  final T value;
  final String label;
  final String? caption;
  final Widget? leading;

  /// Shifts the row right, e.g. a subcategory under its parent.
  final bool indented;
  const PickOption(this.value, this.label, {this.caption, this.leading, this.indented = false});
}

/// A list to choose one thing from, with a check on the current choice.
/// Null when it was closed without choosing.
Future<PickOption<T>?> pickOption<T>(
  BuildContext context, {
  required String title,
  required List<PickOption<T>> options,
  T? selected,
}) =>
    showAppSheet<PickOption<T>>(
      context,
      (ctx) => AppSheet(
        title: title,
        scrolls: options.length <= 6,
        padding: const EdgeInsets.only(bottom: 8),
        child: options.length <= 6
            ? Column(children: [for (final o in options) _OptionRow(o, o.value == selected)])
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: options.length,
                itemBuilder: (_, i) => _OptionRow(options[i], options[i].value == selected),
              ),
      ),
    );

class _OptionRow<T> extends StatelessWidget {
  final PickOption<T> option;
  final bool selected;
  const _OptionRow(this.option, this.selected);

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: option.indented ? 24 : 0),
        child: AppRow(
          leading: option.leading,
          title: option.label,
          caption: option.caption,
          selected: selected,
          trailing: selected
              ? const SizedBox(
                  width: 44,
                  child: ExcludeSemantics(child: Icon(Icons.check_outlined, size: 20, color: AppColors.primaryNavy)),
                )
              : null,
          onTap: () => Navigator.pop(context, option),
        ),
      );
}
