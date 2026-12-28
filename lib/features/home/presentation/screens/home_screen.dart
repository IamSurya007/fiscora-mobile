import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/services/amount_privacy.dart';
import '../../../../core/widgets/app_sheet.dart';
import '../../../../core/widgets/page_parts.dart';
import '../../../../core/widgets/section_card.dart';
import '../../../../core/widgets/sync_refresh.dart';
import '../../../../core/widgets/transaction_tile.dart';
import '../../../../core/widgets/user_avatar.dart';
import '../../../accounts/presentation/widgets/accounts_card.dart';
import '../../../ai_chat/screens/spendly_ai_chat_screen.dart';
import '../../../expenses/screens/add_expense_sheet.dart';
import '../../../expenses/screens/review_inbox_screen.dart';
import '../../../expenses/screens/sms_scan_sheet.dart';
import '../../../expenses/services/expense_providers.dart';
import '../../../investments/screens/add_investment_sheet.dart';
import '../../../loans/screens/add_loan_sheet.dart';
import '../../../networth/presentation/widgets/net_worth_card.dart';
import '../widgets/balance_card.dart';
import '../widgets/quick_actions.dart';

class HomeScreen extends ConsumerStatefulWidget {
  final User user;
  final VoidCallback onSeeAll;
  final VoidCallback onProfileTap;

  const HomeScreen({
    super.key,
    required this.user,
    required this.onSeeAll,
    required this.onProfileTap,
  });

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final hidden = ref.watch(hideAmountsProvider);
    final firstName = (widget.user.displayName ?? '').trim().split(RegExp(r'\s+')).first;
    const gap = SizedBox(height: AppSpacing.cardGap);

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
                  title: firstName.isEmpty ? 'Hi' : 'Hi, $firstName',
                  actions: [
                    IconButton(
                      tooltip: hidden ? 'Show amounts' : 'Hide amounts',
                      icon: Icon(hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                      onPressed: () => ref.read(hideAmountsProvider.notifier).state = !hidden,
                    ),
                    IconButton(
                      tooltip: 'Ask Fiscora AI',
                      icon: const Icon(Icons.auto_awesome_outlined),
                      onPressed: () =>
                          Navigator.push(context, MaterialPageRoute(builder: (_) => const SpendlyAiChatScreen())),
                    ),
                    // The only way to Profile and settings
                    IconButton(
                      tooltip: 'Profile and settings',
                      icon: UserAvatar(name: widget.user.displayName ?? '', photoUrl: widget.user.photoURL),
                      onPressed: widget.onProfileTap,
                    ),
                  ],
                ),
                const BalanceCard(),
                gap,
                const _ReviewRow(),
                QuickActions(
                  onAddCashSpend: () => showAddExpenseSheet(context, method: 'cash'),
                  onScanSms: () => showAppSheet(context, (_) => const SmsScanSheet()),
                  onAddLoan: () => showAppSheet(context, (_) => const AddLoanSheet()),
                  onAddInvestment: () => showAppSheet(context, (_) => const AddInvestmentSheet()),
                ),
                gap,
                const NetWorthCard(),
                gap,
                const AccountsCard(),
                gap,
                _recent(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _recent() {
    final async = ref.watch(visibleExpensesProvider);
    final expenses = async.valueOrNull;
    if (expenses == null) {
      return async.hasError
          ? PageMessage.error(
              title: "Couldn't load your transactions.",
              onAction: () => ref.invalidate(expensesStreamProvider),
              inCard: true,
            )
          : const SkeletonList(rows: 4, hero: false);
    }
    if (expenses.isEmpty) {
      return PageMessage(
        icon: Icons.receipt_long_outlined,
        title: 'No transactions yet',
        message: 'Your spending and income show up here.',
        actionLabel: 'Add transaction',
        onAction: () => showAddExpenseSheet(context),
        inCard: true,
      );
    }
    return SectionCard.rows(
      icon: Icons.receipt_long_outlined,
      title: 'Recent transactions',
      trailing: SectionAction(label: 'See all', onTap: widget.onSeeAll),
      child: CardRows(
        children: [
          for (final e in expenses.take(4))
            TransactionTile(
              key: ValueKey('recent-${e.id}'),
              expense: e,
              showDate: true,
            ),
        ],
      ),
    );
  }
}

/// "2 transactions to review": the way into the review inbox.
class _ReviewRow extends ConsumerWidget {
  const _ReviewRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(reviewQueueProvider).length;
    if (count == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.cardGap),
      child: AppCard(
        child: AppRow(
          leading: const IconBox(icon: Icons.inbox_outlined, color: AppColors.primaryNavy),
          title: '$count transaction${count == 1 ? '' : 's'} to review',
          titleLines: 2,
          chevron: true,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ReviewInboxScreen())),
        ),
      ),
    );
  }
}
