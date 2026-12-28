import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../../../core/widgets/sync_refresh.dart';
import '../investment_facts.dart';
import '../models/investment_model.dart';
import '../services/investment_providers.dart';
import 'add_investment_sheet.dart';
import 'investment_card.dart';

class InvestmentsScreen extends ConsumerWidget {
  const InvestmentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(investmentsStreamProvider);
    final investments = async.valueOrNull;
    final money = ref.watch(moneyProvider);
    void add() => showAppSheet(context, (_) => const AddInvestmentSheet());

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: SyncRefresh(
          child: ContentWidth(
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(bottom: tabEnd(context)),
              children: [
                TabHeader(
                  title: 'Investments',
                  actions: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilledButton(onPressed: add, child: const Text('Add')),
                    ),
                  ],
                ),
                if (investments == null)
                  async.hasError
                      ? PageMessage.error(
                          title: "Couldn't load your investments.",
                          onAction: () => ref.invalidate(investmentsStreamProvider),
                          inCard: true,
                        )
                      : const SkeletonList()
                else if (investments.isEmpty)
                  PageMessage(
                    icon: Icons.savings_outlined,
                    title: 'No investments yet',
                    message: 'Add your deposits, SIPs and funds to see them in your net worth.',
                    actionLabel: 'Add investment',
                    onAction: add,
                    inCard: true,
                  )
                else
                  ..._content(investments, money),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(List<Investment> investments, Money money) {
    final totals = InvestmentTotals.of(investments);
    final next = totals.nextToMature;
    final sorted = [...investments]..sort((a, b) => a.maturityDate.compareTo(b.maturityDate));
    final matured = sorted.where((i) => i.isMatured).toList();
    final running = sorted.where((i) => !i.isMatured).toList();
    final stats = [
      if (totals.inDeposits > 0) (label: 'In deposits', value: money(totals.inDeposits), color: null),
      if (totals.monthly > 0) (label: 'Going in monthly', value: money(totals.monthly), color: null),
    ];
    return [
      if (stats.isNotEmpty || next != null)
        AppCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (stats.isNotEmpty) StatRow(stats),
              if (next != null) ...[
                if (stats.isNotEmpty) const SizedBox(height: 12),
                Text('Next to mature: ${next.name}, ${shortDate(next.maturityDate)}', style: AppTextStyles.caption),
              ],
            ],
          ),
        ),
      if (matured.isNotEmpty) ...[
        const GroupTitle('Matured'),
        ..._cards(matured),
        if (running.isNotEmpty) const GroupTitle('In progress'),
      ] else
        const SizedBox(height: AppSpacing.cardGap),
      ..._cards(running),
    ];
  }

  List<Widget> _cards(List<Investment> items) => [
        for (final (n, i) in items.indexed)
          Padding(
            padding: EdgeInsets.only(top: n == 0 ? 0 : AppSpacing.cardGap),
            child: InvestmentCard(key: ValueKey('investment-${i.id}'), investment: i),
          ),
      ];
}
