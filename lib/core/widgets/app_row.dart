import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text_styles.dart';
import '../services/amount_privacy.dart';
import 'amount_text.dart';

/// One line of a card: icon square, title and caption, amount on the right.
/// The whole row is the target. A name shortens before an amount does; an
/// amount that would shrink below 70% moves to its own line.
class AppRow extends StatelessWidget {
  final Widget? leading;
  final String title;
  final TextStyle? titleStyle;
  final int titleLines;
  final String? caption;
  final Color? captionColor;
  final int captionLines;
  final String? value;
  final Color? valueColor;

  /// A word or two under the amount, e.g. "To review" or "left".
  final String? note;
  final Color? noteColor;

  /// Next to the title, e.g. a status pill.
  final Widget? pill;

  /// A control with its own tap area: switch, menu, checkbox.
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Only when the row leaves the screen.
  final bool chevron;

  /// Set when tapping opens details of the row itself.
  final bool? expanded;
  final bool? selected;

  /// Under the row's text, e.g. a share bar.
  final Widget? below;

  /// Replaces "title, caption, value" for a screen reader.
  final String? spoken;
  final double horizontalPadding;
  final double? minHeight;

  /// Space above and below the row's content.
  final EdgeInsets vertical;

  const AppRow({
    super.key,
    this.leading,
    required this.title,
    this.titleStyle,
    this.titleLines = 2,
    this.caption,
    this.captionColor,
    this.captionLines = 1,
    this.value,
    this.valueColor,
    this.note,
    this.noteColor,
    this.pill,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.chevron = false,
    this.expanded,
    this.selected,
    this.below,
    this.spoken,
    this.horizontalPadding = AppSpacing.cardPadding,
    this.minHeight,
    this.vertical = const EdgeInsets.symmetric(vertical: 8),
  });

  @override
  Widget build(BuildContext context) {
    final hasTrailing = trailing != null;
    final main = Semantics(
      container: true,
      button: onTap != null,
      expanded: expanded,
      selected: selected,
      label: spokenAmounts(spoken ?? [title, caption, value, note].whereType<String>().where((s) => s.isNotEmpty).join(', ')),
      onTap: onTap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight ?? (caption == null && leading == null ? 44 : 56)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, vertical.top, hasTrailing ? 4 : horizontalPadding, vertical.bottom),
            child: Row(
              children: [
                if (leading != null) ...[leading!, const SizedBox(width: AppSpacing.gap)],
                Expanded(child: _content(context)),
                if (chevron) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right_outlined, size: 18, color: AppColors.textSecondary),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (!hasTrailing) return main;
    return Row(children: [Expanded(child: main), trailing!, SizedBox(width: horizontalPadding >= 16 ? 4 : 0)]);
  }

  Widget _content(BuildContext context) {
    final body = NameAndAmount(
      name: title,
      nameStyle: titleStyle,
      nameLines: titleLines,
      caption: caption,
      captionColor: captionColor,
      captionLines: captionLines,
      amount: value,
      amountStyle: AppTextStyles.h3.copyWith(color: valueColor),
      note: note,
      noteColor: noteColor,
      pill: pill,
    );
    if (below == null) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [body, const SizedBox(height: 8), below!],
    );
  }
}

/// Whether text is set so large that things side by side move under each other.
bool isLargeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 12;

/// Name and caption on the left, an amount and a word on the right. The name
/// shortens before the amount does. With large text, or when the amount would
/// shrink below 70%, the amount moves under the name.
class NameAndAmount extends StatelessWidget {
  final String name;
  final TextStyle? nameStyle;
  final int nameLines;
  final String? caption;
  final Color? captionColor;
  final int captionLines;
  final String? amount;
  final TextStyle amountStyle;
  final String? note;
  final Color? noteColor;
  final Widget? pill;

  const NameAndAmount({
    super.key,
    required this.name,
    this.nameStyle,
    this.nameLines = 2,
    this.caption,
    this.captionColor,
    this.captionLines = 1,
    this.amount,
    required this.amountStyle,
    this.note,
    this.noteColor,
    this.pill,
  });

  @override
  Widget build(BuildContext context) {
    final names = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(name, style: nameStyle ?? AppTextStyles.h3, maxLines: nameLines, overflow: TextOverflow.ellipsis),
            ),
            if (pill != null) ...[const SizedBox(width: 8), pill!],
          ],
        ),
        if (caption != null && caption!.isNotEmpty)
          Text(
            caption!,
            style: AppTextStyles.caption.copyWith(color: captionColor),
            maxLines: captionLines,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
    final amount = this.amount;
    if (amount == null) return names;

    // A plain grey word informs; a coloured one asks for attention.
    final noteText = note == null
        ? null
        : Text(note!, style: (noteColor == null ? AppTextStyles.caption : AppTextStyles.captionMedium).copyWith(color: noteColor));
    return LayoutBuilder(
      builder: (context, box) {
        final room = box.maxWidth * 0.62;
        final natural = textWidth(context, amount, amountStyle);
        if (isLargeText(context) || natural * AmountText.minScale > room) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              names,
              Row(
                children: [
                  Flexible(child: AmountText(amount, style: amountStyle)),
                  if (noteText != null) ...[const SizedBox(width: 6), noteText],
                ],
              ),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: names),
            const SizedBox(width: AppSpacing.gap),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: room - AppSpacing.gap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  AmountText(amount, style: amountStyle, alignment: Alignment.centerRight),
                  if (noteText != null) noteText,
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Rows with a hairline between them, starting under the row title.
class CardRows extends StatelessWidget {
  final List<Widget> children;
  final double indent;
  const CardRows({super.key, required this.children, this.indent = AppSpacing.rowIndent});

  /// For rows without an icon square.
  const CardRows.plain({super.key, required this.children}) : indent = AppSpacing.cardPadding;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) RowDivider(indent: indent),
            child,
          ],
        ],
      );
}

class RowDivider extends StatelessWidget {
  final double indent;
  const RowDivider({super.key, this.indent = AppSpacing.rowIndent});

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, thickness: 1, indent: indent, endIndent: AppSpacing.cardPadding, color: AppColors.borderLight);
}

/// The 36 square behind a row's icon or initial.
class IconBox extends StatelessWidget {
  final IconData? icon;
  final String? letter;

  /// Tints the square, e.g. with the colour of an account.
  final Color? color;
  const IconBox({super.key, this.icon, this.letter, this.color});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          width: AppSpacing.rowIcon,
          height: AppSpacing.rowIcon,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color?.withValues(alpha: 0.12) ?? AppColors.inputFill,
            borderRadius: BorderRadius.circular(AppSpacing.iconRadius),
          ),
          child: icon != null
              ? Icon(icon, size: 18, color: color ?? AppColors.textSecondary)
              : Text(
                  letter ?? '?',
                  textScaler: TextScaler.noScaling,
                  style: AppTextStyles.h3.copyWith(color: color ?? AppColors.textSecondary),
                ),
        ),
      );
}

/// First letter of a name as people see it, so Hindi, Tamil and emoji names
/// are not cut in the middle of a character.
String initialOf(String name) {
  final t = name.trim();
  return t.isEmpty ? '?' : t.characters.first.toUpperCase();
}

/// 20 high label. Only for Overdue, Near limit, Over, Paid and Unpaid.
class StatusPill extends StatelessWidget {
  final String text;
  final Color color;
  final Color background;
  const StatusPill.warning(this.text, {super.key})
      : color = AppColors.warningText,
        background = AppColors.warningBg;
  const StatusPill.danger(this.text, {super.key})
      : color = AppColors.expenseRed,
        background = AppColors.dangerBg;
  const StatusPill.success(this.text, {super.key})
      : color = AppColors.incomeGreen,
        background = AppColors.successBg;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 20),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: AppTextStyles.captionMedium.copyWith(color: color), maxLines: 1),
      );
}

typedef MenuAction = ({String label, VoidCallback onTap, bool danger});

/// The "more" menu of a row or screen; the danger item goes last.
class RowMenu extends StatelessWidget {
  final String tooltip;
  final List<MenuAction> actions;
  final bool enabled;
  const RowMenu({super.key, required this.tooltip, required this.actions, this.enabled = true});

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
        tooltip: tooltip,
        enabled: enabled,
        icon: const Icon(Icons.more_vert_outlined, size: 20, color: AppColors.textSecondary),
        onSelected: (i) => actions[i].onTap(),
        itemBuilder: (_) => [
          for (final (i, a) in actions.indexed)
            PopupMenuItem(
              value: i,
              height: 44,
              child: Text(a.label, style: a.danger ? AppTextStyles.bodyMedium.copyWith(color: AppColors.expenseRed) : null),
            ),
        ],
      );
}

/// Label and value on one line of a detail sheet, 40 high. A value too long for
/// its side moves under the label.
class FactLine extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  /// A second line under the value, e.g. "Overdue by 2 days".
  final String? note;
  final Color? noteColor;
  final VoidCallback? onTap;
  const FactLine(this.label, this.value, {super.key, this.color, this.note, this.noteColor, this.onTap});

  @override
  Widget build(BuildContext context) {
    final valueStyle = (onTap == null ? AppTextStyles.label : AppTextStyles.labelMedium)
        .copyWith(color: onTap != null ? AppColors.linkText : color ?? AppColors.primaryNavy);
    final line = ConstrainedBox(
      constraints: BoxConstraints(minHeight: onTap == null ? 40 : 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: LayoutBuilder(
          builder: (context, box) {
            final under = textWidth(context, value, valueStyle) + textWidth(context, label, AppTextStyles.label) + 16 > box.maxWidth;
            final values = Column(
              crossAxisAlignment: under ? CrossAxisAlignment.start : CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                PrivateText(value, style: valueStyle),
                if (note != null) PrivateText(note!, style: AppTextStyles.captionMedium.copyWith(color: noteColor)),
              ],
            );
            if (under) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [Text(label, style: AppTextStyles.label), const SizedBox(height: 2), values],
              );
            }
            return Row(children: [Text(label, style: AppTextStyles.label), const Spacer(), values]);
          },
        ),
      ),
    );
    return MergeSemantics(child: onTap == null ? line : Semantics(button: true, child: InkWell(onTap: onTap, child: line)));
  }
}

/// Lines of a detail sheet with a hairline between them.
class FactLines extends StatelessWidget {
  final List<Widget> children;
  const FactLines({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const Divider(height: 1),
            child,
          ],
        ],
      );
}

/// "Paid (3)" with an arrow: opens a part of a card in place.
class ExpandRow extends StatelessWidget {
  final String label;
  final bool open;
  final VoidCallback onTap;
  final double padding;
  const ExpandRow({super.key, required this.label, required this.open, required this.onTap, this.padding = 0});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        expanded: open,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: padding),
              child: Row(
                children: [
                  Expanded(child: Text(label, style: AppTextStyles.labelMedium)),
                  Icon(
                    open ? Icons.expand_less_outlined : Icons.expand_more_outlined,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
