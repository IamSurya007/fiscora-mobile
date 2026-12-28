import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_text_styles.dart';
import 'amount_text.dart';
import 'section_card.dart';

export 'app_row.dart';

/// Keeps content readable on tablets: at most 600 wide, centred.
class ContentWidth extends StatelessWidget {
  final Widget child;
  const ContentWidth({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.maxContentWidth),
          child: child,
        ),
      );
}

/// A screen opened from another one: back arrow, title on the left, 56 high.
class PushedPage extends StatelessWidget {
  final String title;
  final List<Widget>? actions;
  final Widget body;
  final Widget? footer;
  const PushedPage({super.key, required this.title, required this.body, this.actions, this.footer});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: PageTitle(title),
          actions: actions,
        ),
        body: SafeArea(top: false, bottom: footer != null, child: ContentWidth(child: body)),
        bottomNavigationBar: footer,
      );
}

/// The name of a page. One that does not fit on a line, such as a long account
/// name, gets two smaller lines instead of losing its end.
class PageTitle extends StatelessWidget {
  final String text;
  const PageTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final style = DefaultTextStyle.of(context).style;
        if (textWidth(context, text, style) <= box.maxWidth) return Text(text, maxLines: 1);
        return Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontSize: 15, height: 1.25),
          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
        );
      });
}

/// Bottom padding for the last item of a pushed page.
double pageEnd(BuildContext context) => 32 + MediaQuery.viewPaddingOf(context).bottom;

/// Title row of a tab: 22/600 with icon buttons on the right.
class TabHeader extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  const TabHeader({super.key, required this.title, this.actions = const []});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.only(left: AppSpacing.screenPadding, right: 8),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: AppTextStyles.h1, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
              ...actions,
            ],
          ),
        ),
      );
}

/// Centred message for an empty, offline or failed page: a small icon, a line
/// of text and one action.
class PageMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Without a card behind it the message is centred in the space there is.
  final bool inCard;

  const PageMessage({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.inCard = false,
  });

  const PageMessage.offline({super.key, required String this.message, this.onAction, this.inCard = false})
      : icon = Icons.cloud_off_outlined,
        title = "Couldn't load this",
        actionLabel = onAction == null ? null : 'Try again';

  /// "Couldn't load your loans." with a way to try again. Never the raw error.
  const PageMessage.error({super.key, required this.title, required this.onAction, this.message, this.inCard = false})
      : icon = Icons.error_outline_outlined,
        actionLabel = 'Try again';

  @override
  Widget build(BuildContext context) {
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 24, color: AppColors.textSecondary),
        const SizedBox(height: 12),
        Text(title, style: AppTextStyles.h3, textAlign: TextAlign.center),
        if (message != null) ...[
          const SizedBox(height: 4),
          Text(message!, style: AppTextStyles.label, textAlign: TextAlign.center),
        ],
        if (actionLabel != null) ...[
          const SizedBox(height: AppSpacing.md),
          OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ],
    );
    if (inCard) return AppCard(padding: const EdgeInsets.all(AppSpacing.lg), child: SizedBox(width: double.infinity, child: body));
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(AppSpacing.xl), child: body));
  }
}

/// [PageMessage] that can still be pulled to refresh.
class ScrollableMessage extends StatelessWidget {
  final Widget child;
  const ScrollableMessage({super.key, required this.child});

  @override
  Widget build(BuildContext context) => CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
      );
}

/// Grey shapes in place of content that is loading for the first time. They
/// appear after 150ms, so a fast load never flashes them.
class SkeletonList extends StatefulWidget {
  final int rows;

  /// A card with one big number above the rows.
  final bool hero;
  const SkeletonList({super.key, this.rows = 5, this.hero = true});

  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList> with SingleTickerProviderStateMixin {
  // Made in initState: loading can end before it is first used.
  late final AnimationController _pulse;
  bool _visible = false;
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1, lowerBound: 0.5);
    _delay = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      setState(() => _visible = true);
      if (!MediaQuery.disableAnimationsOf(context)) _pulse.repeat(reverse: true);
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  Widget _bar(double width, double height) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: AppColors.inputFill, borderRadius: BorderRadius.circular(6)),
      );

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading',
        excludeSemantics: true,
        child: !_visible
            ? const SizedBox(width: double.infinity)
            : FadeTransition(
                opacity: _pulse,
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: Column(
                    children: [
                      if (widget.hero) ...[
                        AppCard(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [_bar(80, 12), const SizedBox(height: 14), _bar(168, 28), const SizedBox(height: 14), _bar(120, 12)],
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.cardGap),
                      ],
                      AppCard(
                        child: Column(
                          children: [
                            for (var i = 0; i < widget.rows; i++)
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                child: Row(
                                  children: [
                                    _bar(36, 36),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [_bar(i.isEven ? 132 : 104, 12), const SizedBox(height: 8), _bar(72, 10)],
                                      ),
                                    ),
                                    _bar(56, 12),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      );
}

/// Old content at 60% while new content loads over it.
class Reloading extends StatelessWidget {
  final bool active;
  final Widget child;
  const Reloading({super.key, required this.active, required this.child});

  @override
  Widget build(BuildContext context) =>
      AnimatedOpacity(opacity: active ? 0.6 : 1, duration: AppMotion.page, child: child);
}

/// Steps through months; [onNext] is null on the current month.
class MonthStepper extends StatelessWidget {
  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;

  /// In place of the month, e.g. "FY 2026-27".
  final String? label;
  final String unit;
  const MonthStepper({
    super.key,
    required this.month,
    required this.onPrevious,
    this.onNext,
    this.label,
    this.unit = 'month',
  });

  @override
  Widget build(BuildContext context) => Row(
        children: [
          IconButton(
            tooltip: 'Previous $unit',
            icon: const Icon(Icons.chevron_left_outlined, size: 20),
            onPressed: onPrevious,
          ),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                label ?? DateFormat('MMMM yyyy').format(month),
                style: AppTextStyles.buttonText,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next $unit',
            icon: const Icon(Icons.chevron_right_outlined, size: 20),
            onPressed: onNext,
          ),
        ],
      );
}

/// Quiet text on grey inside a sheet, e.g. an estimate.
class QuietNote extends StatelessWidget {
  final String text;
  const QuietNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.inputFill, borderRadius: BorderRadius.circular(12)),
        child: PrivateText(text, style: AppTextStyles.label),
      );
}

/// Quiet explanatory line, e.g. a disclaimer.
class InfoNote extends StatelessWidget {
  final String text;
  const InfoNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outlined, size: 16, color: AppColors.textSecondary),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: AppTextStyles.caption)),
          ],
        ),
      );
}

/// Bottom padding for the last item of a tab: clears the bottom bar and the
/// add button above it.
double tabEnd(BuildContext context) => AppSpacing.navClearance + MediaQuery.viewPaddingOf(context).bottom;
