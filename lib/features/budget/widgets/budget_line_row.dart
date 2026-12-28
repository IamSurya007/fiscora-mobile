import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/widgets/app_row.dart';
import '../../../core/widgets/section_card.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/widgets/category_icon.dart';
import '../budget_summary.dart';

/// What is left of one category's limit, and how much of it is used.
class BudgetLineRow extends ConsumerWidget {
  final BudgetLine line;
  final VoidCallback? onTap;
  const BudgetLineRow({super.key, required this.line, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final category = ref.watch(categoryRegistryProvider).categoryOrFallback(line.categoryId);
    final limited = line.limit > 0;
    final amount = money(limited ? line.left.abs() : line.spent);
    final used = limited ? '${money(line.spent)} of ${money(line.limit)}' : 'No limit';
    final word = !limited
        ? 'spent'
        : line.isOver
            ? 'over'
            : line.isUsedUp
                ? 'used up'
                : line.isNear
                    ? 'nearly used'
                    : 'left';
    return AppRow(
      vertical: const EdgeInsets.only(top: 12, bottom: 10),
      leading: ExcludeSemantics(child: CategoryIcon(category: category)),
      title: category.name,
      caption: used,
      captionLines: 2,
      value: amount,
      valueColor: line.isOver ? AppColors.expenseRed : null,
      note: word,
      noteColor: line.isOver ? AppColors.expenseRed : (line.isNear ? AppColors.warningText : null),
      spoken: limited
          ? '${category.name}, $amount ${line.isOver ? 'over' : 'left'}, $used used'
              '${line.isNear ? ', nearly used' : line.isUsedUp ? ', used up' : ''}'
          : '${category.name}, $amount spent, no limit',
      below: limited ? ShareBar(money.hidden ? null : line.share, over: line.isOver) : null,
      onTap: onTap,
    );
  }
}
