import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_spacing.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../../../core/widgets/sync_refresh.dart';
import '../models/loan_model.dart';
import '../services/loan_providers.dart';
import 'add_loan_sheet.dart';
import 'loan_card.dart';

class LoansScreen extends ConsumerStatefulWidget {
  const LoansScreen({super.key});

  @override
  ConsumerState<LoansScreen> createState() => _LoansScreenState();
}

class _LoansScreenState extends ConsumerState<LoansScreen> {
  bool _showPaid = false;

  void _add() => showAppSheet(context, (_) => const AddLoanSheet());

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(loansStreamProvider);
    final loans = async.valueOrNull;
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
                  title: 'Loans',
                  actions: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilledButton(onPressed: _add, child: const Text('Add')),
                    ),
                  ],
                ),
                if (loans == null)
                  async.hasError
                      ? PageMessage.error(
                          title: "Couldn't load your loans.",
                          onAction: () => ref.invalidate(loansStreamProvider),
                          inCard: true,
                        )
                      : const SkeletonList()
                else if (loans.isEmpty)
                  PageMessage(
                    icon: Icons.handshake_outlined,
                    title: 'No loans yet',
                    message: 'Keep track of money you borrowed or lent.',
                    actionLabel: 'Add loan',
                    onAction: _add,
                    inCard: true,
                  )
                else
                  ..._content(loans),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(List<Loan> loans) {
    final money = ref.watch(moneyProvider);
    List<Loan> active(String type) => loans.where((l) => l.type == type && !l.isPaid).toList()
      // What is due first comes first; loans without a date last.
      ..sort((a, b) => (a.nextDueDate ?? DateTime(9999)).compareTo(b.nextDueDate ?? DateTime(9999)));
    final taken = active('taken');
    final given = active('given');
    final paid = loans.where((l) => l.isPaid).toList();
    double sum(List<Loan> l, double Function(Loan) of) => l.fold(0.0, (s, x) => s + of(x));
    final month = appNow().add(const Duration(days: 30));

    return [
      AppCard(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HeroAmount(label: taken.any((l) => l.interestRate > 0 || l.hasAgreedTotal) ? 'You owe, with interest' : 'You owe', value: money(sum(taken, (l) => l.outstanding))),
            const SizedBox(height: 12),
            StatRow([
              (label: 'Due by ${shortDate(month)}', value: money(sum(taken, (l) => l.dueBy(month))), color: null),
              (label: 'Owed to you', value: money(sum(given, (l) => l.outstanding)), color: null),
            ]),
          ],
        ),
      ),
      if (taken.isNotEmpty) ...[const GroupTitle('Borrowed'), ..._cards(taken)],
      if (given.isNotEmpty) ...[const GroupTitle('Lent'), ..._cards(given)],
      if (paid.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.cardGap),
        ExpandRow(
          label: 'Paid (${paid.length})',
          open: _showPaid,
          padding: 20,
          onTap: () => setState(() => _showPaid = !_showPaid),
        ),
        if (_showPaid) ..._cards(paid),
      ],
    ];
  }

  List<Widget> _cards(List<Loan> loans) => [
        for (final (i, l) in loans.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpacing.cardGap),
            child: LoanCard(key: ValueKey('loan-${l.id}'), loan: l),
          ),
      ];
}
