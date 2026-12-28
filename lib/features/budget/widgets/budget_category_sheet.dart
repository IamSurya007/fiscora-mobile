import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_row.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/section_card.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/widgets/category_icon.dart';
import '../../expenses/services/expense_providers.dart';
import '../budget_summary.dart';
import 'budget_limit_sheets.dart';

/// One category's budget in [month]: what is left, and where the rest went.
class BudgetCategorySheet extends ConsumerWidget {
  final String categoryId;
  final DateTime month;
  const BudgetCategorySheet({super.key, required this.categoryId, required this.month});

  static const _shown = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final registry = ref.watch(categoryRegistryProvider);
    final category = registry.categoryOrFallback(categoryId);
    final budget = ref.watch(budgetProvider).valueOrNull ?? const {};
    final expenses = ref.watch(visibleExpensesProvider).valueOrNull ?? const [];
    final line = BudgetSummary.of(expenses, budget, month).lines.where((l) => l.categoryId == categoryId).firstOrNull ??
        BudgetLine(categoryId: categoryId, spent: spentIn(expenses, categoryId, month), limit: 0);
    final limited = line.limit > 0;
    final today = monthProgress(month);
    final name = DateFormat('MMMM').format(month);
    final others = line.parts.skip(_shown).fold(0.0, (s, p) => s + p.$2);

    return AppSheet(
      title: category.name,
      leading: ExcludeSemantics(child: CategoryIcon(category: category)),
      footer: SheetActions(
        main: OutlinedButton(
          style: sheetButton,
          onPressed: () {
            final nav = Navigator.of(context)..pop();
            showBudgetLimit(nav.context, category, limitIn(budget, categoryId));
          },
          child: Text(limited ? 'Edit limit' : 'Set limit'),
        ),
        second: OutlinedButton(
          style: sheetButton,
          onPressed: () {
            final request = ref.read(transactionsRequestProvider.notifier);
            Navigator.pop(context);
            request.state = (search: null, categoryId: categoryId, month: month);
          },
          child: const Text('See payments'),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmountText(
            money(limited ? line.left.abs() : line.spent),
            style: AppTextStyles.balanceLarge.copyWith(color: line.isOver ? AppColors.expenseRed : null),
          ),
          Text(
            !limited
                ? 'spent in $name, no limit'
                : line.isOver
                    ? 'over the limit in $name'
                    : 'left in $name',
            style: AppTextStyles.label,
          ),
          if (limited) ...[
            const SizedBox(height: 12),
            ShareBar(money.hidden ? null : line.share, over: line.isOver),
            const SizedBox(height: 8),
            BarCaptions('${money(line.spent)} of ${money(line.limit)}', null),
            if (today != null && line.left > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: PrivateText(aDay(money, line.left, today.left), style: AppTextStyles.label),
              ),
          ],
          if (line.spent > 0) ...[
            const SizedBox(height: 16),
            Semantics(header: true, child: Text('Where it went', style: AppTextStyles.labelMedium)),
            FactLines(
              children: [
                for (final (id, amount) in line.parts.take(_shown))
                  FactLine(
                    id == categoryId ? '${category.name}, no subcategory' : registry.byId(id)?.name ?? 'Other',
                    money(amount),
                  ),
                if (others != 0) FactLine('Everything else', money(others)),
                if (line.rest != 0) FactLine('Split or spread payments', money(line.rest)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// "About ₹5,157 a day for 4 days."
String aDay(Money money, double left, int days) =>
    'About ${money((left / days).floor())} a day for $days day${days == 1 ? '' : 's'}.';
