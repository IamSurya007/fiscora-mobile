import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text_styles.dart';
import '../services/amount_privacy.dart';
import 'amount_text.dart';
import 'app_row.dart';

/// The app's white block on the grey page: no border, no shadow.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  /// Space between the card and the edge of the screen.
  final double margin;

  const AppCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.onTap,
    this.margin = AppSpacing.screenPadding,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(horizontal: margin),
        child: Material(
          color: AppColors.cardSurface,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          child: InkWell(
            onTap: onTap,
            child: Padding(padding: padding, child: child),
          ),
        ),
      );
}

/// An [AppCard] with a quiet title row above its body.
class SectionCard extends StatelessWidget {
  final IconData icon;
  final String title;

  /// Shown at the right of the title, e.g. a [SectionAction].
  final Widget? trailing;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final Widget child;

  const SectionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.trailing,
    this.onTap,
    this.padding = bodyPadding,
  });

  /// A card whose body is a list of rows, which bring their own padding.
  const SectionCard.rows({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.trailing,
    this.onTap,
  }) : padding = const EdgeInsets.only(bottom: 4);

  static const bodyPadding = EdgeInsets.fromLTRB(AppSpacing.cardPadding, 4, AppSpacing.cardPadding, AppSpacing.cardPadding);

  @override
  Widget build(BuildContext context) => AppCard(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CardTitle(
              icon: icon,
              title: title,
              trailing: trailing ??
                  (onTap == null
                      ? null
                      : const Padding(
                          padding: EdgeInsets.only(right: 12),
                          child: Icon(Icons.chevron_right_outlined, size: 18, color: AppColors.textSecondary),
                        )),
            ),
            Padding(padding: padding, child: child),
          ],
        ),
      );
}

/// 44 high, with a 16 icon. Also used where a card's title is not a [SectionCard].
class CardTitle extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;
  const CardTitle({super.key, required this.icon, required this.title, this.trailing});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.only(left: AppSpacing.cardPadding, right: 4),
          child: Row(
            children: [
              Icon(icon, size: 16, color: AppColors.textSecondary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: AppTextStyles.labelMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      );
}

/// A text link in a [SectionCard]'s title row.
class SectionAction extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const SectionAction({super.key, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: const ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size(48, 44)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(label, style: AppTextStyles.labelMedium.copyWith(color: AppColors.linkText)),
      );
}

typedef Stat = ({String label, String value, Color? color});

/// Label and amount pairs side by side. When an amount would have to shrink
/// below 70% they become one line each instead.
class StatRow extends StatelessWidget {
  final List<Stat> stats;
  const StatRow(this.stats, {super.key});

  static const double _gap = 16;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final slot = (box.maxWidth - _gap * (stats.length - 1)) / stats.length;
          final tooWide = stats.any((s) => textWidth(context, s.value, AppTextStyles.statValue) * AmountText.minScale > slot);
          TextStyle style(Stat s) => AppTextStyles.statValue.copyWith(color: s.color);

          if (tooWide) {
            return Column(
              children: [
                for (final (i, s) in stats.indexed)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(s.label, style: AppTextStyles.caption)),
                        const SizedBox(width: 12),
                        Flexible(flex: 3, child: AmountText(s.value, style: style(s), alignment: Alignment.centerRight)),
                      ],
                    ),
                  ),
              ],
            );
          }
          return Row(
            // A label on two lines pushes its amount down, not out of line.
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, s) in stats.indexed) ...[
                if (i > 0) const SizedBox(width: _gap),
                Expanded(
                  child: MergeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.label, style: AppTextStyles.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 2),
                        AmountText(s.value, style: style(s)),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      );
}

/// The main number of a screen, with its label above and a line below.
class HeroAmount extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;
  final Color? color;
  final Color? captionColor;
  const HeroAmount({super.key, required this.label, required this.value, this.caption, this.color, this.captionColor});

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: AppTextStyles.label),
            AmountText(value, style: AppTextStyles.balanceLarge.copyWith(color: color)),
            if (caption != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: PrivateText(caption!, style: AppTextStyles.caption.copyWith(color: captionColor)),
              ),
          ],
        ),
      );
}

/// Progress bar, 6 high. Decoration only: the text beside it says the same.
/// [fraction] null keeps the track empty, for hidden amounts: the filled part
/// would give the share away.
class ShareBar extends StatelessWidget {
  final double? fraction;
  final bool over;

  /// Where today is in the month, 0 to 1.
  final double? mark;
  const ShareBar(this.fraction, {super.key, this.over = false, this.mark});

  static const double height = 6;
  static const double markHeight = 12;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) {
            final f = fraction ?? 0;
            final share = f.isFinite ? f.clamp(0.0, 1.0) : 0.0;
            // Anything above nothing can be seen.
            final filled = share == 0 ? 0.0 : (box.maxWidth * share).clamp(2.0, box.maxWidth);
            const radius = BorderRadius.all(Radius.circular(height / 2));
            final bar = SizedBox(
              height: height,
              child: ClipRRect(
                borderRadius: radius,
                child: ColoredBox(
                  color: AppColors.borderLight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      key: const ValueKey('bar-fill'),
                      width: filled,
                      height: height,
                      decoration: BoxDecoration(
                        color: over ? AppColors.expenseRed : AppColors.primaryNavy,
                        borderRadius: radius,
                      ),
                    ),
                  ),
                ),
              ),
            );
            final m = mark;
            if (m == null) return bar;
            // The mark is 2 wide with a white edge of 1.5 on both sides.
            return SizedBox(
              height: markHeight,
              child: Stack(
                alignment: Alignment.centerLeft,
                clipBehavior: Clip.none,
                children: [
                  bar,
                  Positioned(
                    left: (box.maxWidth * m.clamp(0.0, 1.0) - 2.5).clamp(0.0, box.maxWidth - 5),
                    top: 0,
                    child: Container(
                      key: const ValueKey('today-mark'),
                      width: 5,
                      height: markHeight,
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      color: AppColors.cardSurface,
                      child: const ColoredBox(color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
}

/// Two captions under a bar, at its ends. They take a line each when they do
/// not fit side by side.
class BarCaptions extends StatelessWidget {
  final String start;
  final String? end;
  final TextStyle? startStyle;
  const BarCaptions(this.start, this.end, {super.key, this.startStyle});

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 12,
        children: [
          PrivateText(start, style: startStyle ?? AppTextStyles.caption),
          if (end != null) PrivateText(end!, style: AppTextStyles.caption),
        ],
      );
}

/// A loan or an investment as a card of its own. The whole card opens it; a
/// screen reader hears [spoken] as one sentence and then the button.
class ItemCard extends StatelessWidget {
  final String spoken;
  final VoidCallback onTap;
  final Widget leading;
  final String name;
  final String caption;
  final String amount;
  final Color? amountColor;

  /// What the amount is: "left", "deposited".
  final String note;

  /// Null leaves the bar out; a null fraction in it keeps it empty.
  final Widget? bar;
  final Widget? captions;

  /// The next step, with its button on the right.
  final Widget? step;
  final Widget? button;

  const ItemCard({
    super.key,
    required this.spoken,
    required this.onTap,
    required this.leading,
    required this.name,
    required this.caption,
    required this.amount,
    this.amountColor,
    required this.note,
    this.bar,
    this.captions,
    this.step,
    this.button,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
        child: Material(
          color: AppColors.cardSurface,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          child: InkWell(
            onTap: onTap,
            excludeFromSemantics: true,
            child: Padding(
              // The button's tap area reaches 6 below what is seen of it.
              padding: EdgeInsets.fromLTRB(
                  AppSpacing.cardPadding, AppSpacing.cardPadding, AppSpacing.cardPadding, AppSpacing.cardPadding - (button == null ? 0 : 6)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    container: true,
                    button: true,
                    label: spokenAmounts(spoken),
                    onTap: onTap,
                    excludeSemantics: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 44 even without a bar, for a screen reader's finger.
                        ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: Row(
                          children: [
                            leading,
                            const SizedBox(width: AppSpacing.gap),
                            Expanded(
                              child: NameAndAmount(
                                name: name,
                                caption: caption,
                                captionLines: 2,
                                amount: amount,
                                amountStyle: AppTextStyles.h2.copyWith(color: amountColor),
                                note: note,
                              ),
                            ),
                          ],
                        )),
                        if (bar != null) ...[const SizedBox(height: 8), bar!],
                        if (captions != null) ...[const SizedBox(height: 8), captions!],
                      ],
                    ),
                  ),
                  if (step != null || button != null)
                    Padding(
                      padding: EdgeInsets.only(top: bar == null && captions == null ? 4 : 8),
                      // Beside the step or under it, but the same on every
                      // card of a list.
                      child: LayoutBuilder(
                        builder: (context, box) => box.maxWidth >= 290 && !isLargeText(context)
                            ? Row(
                                children: [
                                  Expanded(child: step == null ? const SizedBox() : ExcludeSemantics(child: step!)),
                                  if (button != null) ...[const SizedBox(width: 12), button!],
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [if (step != null) ExcludeSemantics(child: step!), if (button != null) button!],
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// A name above a group of cards.
class GroupTitle extends StatelessWidget {
  final String text;
  const GroupTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        child: Semantics(header: true, child: Text(text, style: AppTextStyles.h3)),
      );
}

/// One row of a card that is built lazily, a row at a time: the first and last
/// carry the card's corners.
class CardSlice extends StatelessWidget {
  final bool first;
  final bool last;
  final Widget child;
  final double indent;
  const CardSlice({
    super.key,
    required this.first,
    required this.last,
    required this.child,
    this.indent = AppSpacing.rowIndent,
  });

  @override
  Widget build(BuildContext context) {
    const corner = Radius.circular(AppSpacing.cardRadius);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
      child: Material(
        color: AppColors.cardSurface,
        clipBehavior: first || last ? Clip.antiAlias : Clip.none,
        borderRadius: BorderRadius.vertical(top: first ? corner : Radius.zero, bottom: last ? corner : Radius.zero),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!first)
              Divider(
                height: 1,
                thickness: 1,
                indent: indent,
                endIndent: AppSpacing.cardPadding,
                color: AppColors.borderLight,
              ),
            child,
          ],
        ),
      ),
    );
  }
}
