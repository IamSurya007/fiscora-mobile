import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../../expenses/services/expense_providers.dart';
import '../budget_summary.dart';
import 'budget_category_sheet.dart';
import 'budget_limit_sheets.dart';
import 'budget_line_row.dart';

/// What is left of this month's budgets, then one row per category.
class BudgetTab extends ConsumerWidget {
  final DateTime month;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;
  const BudgetTab({super.key, required this.month, required this.onPrevious, this.onNext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final budgetAsync = ref.watch(budgetProvider);
    final expenses = ref.watch(visibleExpensesProvider).valueOrNull ?? const [];
    final budget = budgetAsync.valueOrNull;

    final List<Widget> children;
    if (budget == null) {
      children = [
        budgetAsync.hasError
            ? PageMessage.error(
                title: "Couldn't load your budgets.",
                onAction: () => ref.invalidate(budgetProvider),
                inCard: true,
              )
            : const SkeletonList(),
      ];
    } else if (budget.isEmpty) {
      children = [
        PageMessage(
          icon: Icons.donut_small_outlined,
          title: 'No budgets yet',
          message: 'Set a monthly limit for the categories you want to keep an eye on.',
          actionLabel: 'Set limits',
          onAction: () => showBudgetLimits(context),
          inCard: true,
        ),
      ];
    } else {
      final summary = BudgetSummary.of(expenses, budget, month);
      children = [
        _hero(ref, summary),
        const SizedBox(height: AppSpacing.cardGap),
        SectionCard.rows(
          icon: Icons.donut_small_outlined,
          title: 'Categories',
          trailing: SectionAction(label: 'Set limits', onTap: () => showBudgetLimits(context)),
          child: CardRows(
            children: [
              for (final line in summary.lines)
                BudgetLineRow(
                  line: line,
                  onTap: () => showAppSheet(context, (_) => BudgetCategorySheet(categoryId: line.categoryId, month: month)),
                ),
            ],
          ),
        ),
      ];
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 8, bottom: tabEnd(context)),
      children: children,
    );
  }

  Widget _hero(WidgetRef ref, BudgetSummary s) {
    final money = ref.watch(moneyProvider);
    final today = monthProgress(month);
    final over = s.left < 0;
    final limited = s.limit > 0;
    final income = s.leftFromIncome;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: MonthStepper(month: month, onPrevious: onPrevious, onNext: onNext),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!limited)
                  HeroAmount(label: 'Spent in tracked categories', value: money(s.tracked), caption: 'No limits set yet')
                else ...[
                  HeroAmount(
                    label: over ? 'Over budget by' : (today != null ? 'Left to spend' : 'Left over'),
                    value: money(s.left.abs()),
                    color: over ? AppColors.expenseRed : null,
                  ),
                  const SizedBox(height: 12),
                  ShareBar(
                    money.hidden ? null : s.spent / s.limit,
                    over: over,
                    mark: today == null || money.hidden ? null : today.day / today.days,
                  ),
                  const SizedBox(height: 8),
                  BarCaptions(
                    '${money(s.spent)} of ${money(s.limit)}',
                    today == null ? null : 'Day ${today.day} of ${today.days}',
                  ),
                  if (today != null) ...[
                    const SizedBox(height: 8),
                    PrivateText(
                      s.left > 0
                          ? aDay(money, s.left, today.left)
                          : '${today.left} day${today.left == 1 ? '' : 's'} left this month.',
                      style: AppTextStyles.bodyMedium,
                    ),
                  ],
                ],
                const SizedBox(height: 8),
                PrivateText(
                  income < 0
                      ? 'Over ${today != null ? "this month's" : "the month's"} income by ${money(-income)}'
                      : '${money(income)} left from ${today != null ? "this month's" : "the month's"} income',
                  style: AppTextStyles.caption,
                ),
                if (s.unbudgeted > 0) PrivateText('Not in any budget: ${money(s.unbudgeted)}', style: AppTextStyles.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
