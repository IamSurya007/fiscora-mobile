import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/constants/app_text_styles.dart';
import '../../../../core/services/amount_privacy.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/widgets/page_parts.dart';
import '../../../../core/widgets/section_card.dart';
import '../../models/net_worth.dart';
import '../../services/networth_providers.dart';
import '../widgets/net_worth_sparkline.dart';

/// What each kind of line is called, as a row caption.
const _kinds = {
  'bank': 'Bank account',
  'bank_account': 'Bank account',
  'cash': 'Cash',
  'wallet': 'Wallet',
  'other': 'Account',
  'credit_card': 'Credit card',
  'creditcard': 'Credit card',
  'card': 'Credit card',
};

/// Totals by kind, in the order they are shown.
const _groups = [
  ('bank', 'Bank accounts'),
  ('cash', 'Cash'),
  ('wallet', 'Wallets'),
  ('other', 'Other accounts'),
  ('investments', 'Investments'),
  ('loansGiven', 'Owed to you'),
  ('creditCards', 'Credit cards'),
  ('loansTaken', 'Loans you owe'),
];

/// Net worth with a trend chart, then what is owned and what is owed.
class NetWorthScreen extends ConsumerWidget {
  const NetWorthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final remote = ref.watch(netWorthRemoteProvider);
    final data = remote.valueOrNull;
    final local = ref.watch(localNetWorthProvider);
    final summary = data?.current ?? local;
    final history = data?.history ?? const <NetWorthPoint>[];
    const gap = SizedBox(height: AppSpacing.cardGap);

    final owned = [
      for (final l in summary.accounts.where((l) => !l.isLiability)) (l, _kinds[l.type.toLowerCase()] ?? 'Account'),
      for (final l in summary.investments) (l, 'Investment'),
      for (final l in summary.loans.where((l) => !l.isLiability)) (l, 'Owed to you'),
    ];
    final owed = [
      for (final l in summary.accounts.where((l) => l.isLiability)) (l, l.value < 0 ? 'Credit card, in credit' : 'Credit card'),
      for (final l in summary.loans.where((l) => l.isLiability)) (l, 'Loan'),
    ];
    final groups = [
      for (final (key, label) in _groups)
        if ((summary.byType[key] ?? 0) != 0) 
          // Cards paid more than was owed on them.
          key == 'creditCards' && summary.byType[key]! < 0
              ? ('Credit cards, in credit', -summary.byType[key]!)
              : (label, summary.byType[key]!),
    ];

    return PushedPage(
      title: 'Net worth',
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(netWorthRemoteProvider.future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
          children: [
            AppCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HeroAmount(
                    label: 'Net worth',
                    value: money(summary.netWorth),
                    color: summary.netWorth < 0 ? AppColors.expenseRed : null,
                    caption: data != null
                        ? null
                        : remote.isLoading
                            ? 'Updating…'
                            : 'Offline. Showing accounts on this phone only.',
                  ),
                  const SizedBox(height: AppSpacing.md),
                  StatRow([
                    (label: 'Owned', value: money(summary.assets), color: null),
                    (
                      label: summary.liabilities < 0 ? 'In credit' : 'Owed',
                      value: money(summary.liabilities.abs()),
                      color: null,
                    ),
                  ]),
                  if (data == null && !remote.isLoading) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton(
                        onPressed: () => ref.invalidate(netWorthRemoteProvider),
                        child: const Text('Try again'),
                      ),
                    ),
                  ],
                  if (history.length >= 2) ...[
                    const SizedBox(height: AppSpacing.md),
                    // The line's shape says little without a scale, but its
                    // touch labels would show amounts.
                    NetWorthSparkline(points: history, height: 140, interactive: !money.hidden),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(shortDate(parseDay(history.first.date)), style: AppTextStyles.caption),
                        Text(shortDate(parseDay(history.last.date)), style: AppTextStyles.caption),
                      ],
                    ),
                  ] else if (data != null) ...[
                    const SizedBox(height: 12),
                    Text('A chart shows up here after a few days.', style: AppTextStyles.caption),
                  ],
                ],
              ),
            ),
            if (groups.isNotEmpty) ...[
              gap,
              SectionCard.rows(
                icon: Icons.donut_small_outlined,
                title: 'By type',
                child: CardRows.plain(
                  children: [for (final (label, value) in groups) AppRow(title: label, value: money(value))],
                ),
              ),
            ],
            gap,
            _list('Owned', Icons.account_balance_outlined, owned, money, 'Nothing yet.'),
            gap,
            _list('Owed', Icons.credit_card_outlined, owed, money, 'You owe nothing.'),
          ],
        ),
      ),
    );
  }

  Widget _list(String title, IconData icon, List<(NetWorthLine, String)> lines, Money money, String empty) =>
      lines.isEmpty
          ? SectionCard(icon: icon, title: title, child: Text(empty, style: AppTextStyles.label))
          : SectionCard.rows(
              icon: icon,
              title: title,
              child: CardRows.plain(
                children: [
                  for (final (l, kind) in lines) AppRow(
                      title: l.name,
                      caption: kind,
                      // In credit is said in words, without a minus.
                      value: money(kind.endsWith('in credit') ? -l.value : l.value),
                    ),
                ],
              ),
            );
}
