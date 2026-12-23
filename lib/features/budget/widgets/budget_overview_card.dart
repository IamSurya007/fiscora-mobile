import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_spacing.dart';
import 'package:fiscora/core/utils/money.dart';
import 'package:fiscora/core/widgets/amount_text.dart';
import 'package:fiscora/core/services/amount_privacy.dart';

/// Top-level budget utilisation summary card for the Budget Overview tab.
/// Shows total budgeted vs total spent this month with a progress bar.
class BudgetOverviewCard extends ConsumerWidget {
  final double totalBudgeted;
  /// Spend in the budgeted categories only, so it equals the category cards
  /// added up. Everything else is [unbudgetedSpent].
  final double totalSpent;
  final double unbudgetedSpent;

  /// Income of the month on screen.
  final double income;

  const BudgetOverviewCard({
    super.key,
    required this.totalBudgeted,
    required this.totalSpent,
    this.unbudgetedSpent = 0,
    this.income = 0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const fmt = MoneyFormat();
    final hide = ref.watch(hideAmountsProvider);
    String money(double v) => maskAmount(hide, '₹${fmt.format(v)}');

    final fraction =
        totalBudgeted > 0 ? (totalSpent / totalBudgeted).clamp(0.0, 1.0) : 0.0;
    final pct = totalBudgeted > 0 ? (totalSpent / totalBudgeted * 100).round() : 0;
    final isOver = totalBudgeted > 0 && totalSpent > totalBudgeted;
    final isWarning = !isOver && fraction >= 0.8;

    final barColor = isOver
        ? AppColors.expenseRed
        : isWarning
            ? const Color(0xFFE07B00)
            : AppColors.accent;

    final remaining = totalBudgeted - totalSpent;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.primaryNavy,
        borderRadius: BorderRadius.circular(AppSpacing.largeRadius),
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryNavy.withValues(alpha: 0.2),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: spent / budget
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Month Budget',
                    style: AppTextStyles.caption.copyWith(
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                  const SizedBox(height: 2),
                  AmountText(
                    totalBudgeted > 0 ? money(totalBudgeted) : 'No limit set',
                    style: AppTextStyles.h2.copyWith(color: Colors.white),
                  ),
                ],
              )),
              const SizedBox(width: 8),
              // Pct badge
              if (totalBudgeted > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: barColor.withValues(alpha: isOver ? 0.9 : 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$pct% used',
                    style: AppTextStyles.caption.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),

          const SizedBox(height: AppSpacing.md),

          // Progress bar
          if (totalBudgeted > 0) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: fraction,
                backgroundColor: Colors.white.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation<Color>(barColor),
                minHeight: 8,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],

          // Bottom stats row
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                _MiniStat(
                  label: 'Spent',
                  value: money(totalSpent),
                  color: totalSpent > 0 ? AppColors.expenseRed : Colors.white,
                ),
                if (totalBudgeted > 0) ...[
                  Container(
                    width: 1,
                    height: 30,
                    color: Colors.white.withValues(alpha: 0.15),
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  _MiniStat(
                    label: isOver ? 'Overspent' : 'Remaining',
                    value: money(remaining.abs()),
                    color: isOver ? AppColors.expenseRed : AppColors.incomeGreen,
                  ),
                ],
              ],
            ),
          ),
          if (income > 0) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Income this month ${money(income)}',
              style: AppTextStyles.caption.copyWith(color: Colors.white.withValues(alpha: 0.7)),
            ),
          ],
          if (unbudgetedSpent > 0) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Plus ${money(unbudgetedSpent)} in categories without a budget',
              style: AppTextStyles.caption.copyWith(color: Colors.white.withValues(alpha: 0.7)),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniStat({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 3),
          AmountText(
            value,
            style: AppTextStyles.h3.copyWith(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}
