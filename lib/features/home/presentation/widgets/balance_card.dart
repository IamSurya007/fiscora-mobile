import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/services/amount_privacy.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/section_card.dart';
import '../../../expenses/services/expense_providers.dart';

/// This month at a glance: what was spent, then income and what is left.
class BalanceCard extends ConsumerWidget {
  const BalanceCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final left = ref.watch(monthlyLeftProvider);
    return SectionCard(
      icon: Icons.calendar_today_outlined,
      title: DateFormat('MMMM yyyy').format(currentMonth()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HeroAmount(label: 'Spent this month', value: money(ref.watch(monthlyExpensesProvider))),
          const SizedBox(height: AppSpacing.md),
          StatRow([
            (label: 'Income', value: money(ref.watch(monthlyIncomeProvider)), color: null),
            (
              label: left >= 0 ? 'Left' : 'Over income by',
              value: money(left.abs()),
              color: left >= 0 ? null : AppColors.expenseRed,
            ),
          ]),
        ],
      ),
    );
  }
}
