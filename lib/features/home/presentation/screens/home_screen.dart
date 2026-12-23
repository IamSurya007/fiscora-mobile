import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_text_styles.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/widgets/transaction_tile.dart';
import '../../../expenses/screens/add_expense_sheet.dart';
import '../../../expenses/screens/sms_scan_sheet.dart';
import '../../../expenses/screens/review_inbox_screen.dart';
import '../../../loans/screens/add_loan_sheet.dart';
import '../../../investments/screens/add_investment_sheet.dart';
import '../../../expenses/services/expense_providers.dart';
import '../../../loans/services/loan_providers.dart';
import '../../../investments/services/investment_providers.dart';
import '../../../../core/services/excel_export_service.dart';
import '../../../accounts/presentation/widgets/accounts_carousel.dart';
import '../../../ai_chat/screens/spendly_ai_chat_screen.dart';
import '../../../networth/presentation/widgets/net_worth_card.dart';
import '../widgets/balance_card.dart';
import '../widgets/quick_actions.dart';
import '../../../../core/services/amount_privacy.dart';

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

class _HomeScreenState extends ConsumerState<HomeScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  String _firstName() {
    final name = widget.user.displayName ?? '';
    return name.split(' ').first;
  }

  Future<void> _handleExport(BuildContext context) async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Generating Excel report...'),
        duration: Duration(seconds: 2),
      ),
    );

    try {
      final expenses = ref.read(expensesStreamProvider).valueOrNull ?? [];
      final loans = ref.read(loansStreamProvider).valueOrNull ?? [];
      final investments = ref.read(investmentsStreamProvider).valueOrNull ?? [];

      await ExcelExportService.exportDataToExcel(
        expenses: expenses,
        loans: loans,
        investments: investments,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export failed: ${e.toString()}'),
            backgroundColor: AppColors.expenseRed,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final expensesAsync = ref.watch(expensesStreamProvider);

    return Scaffold(
      backgroundColor: AppColors.pageBackground,
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            // ── Header ────────────────────────────────
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenPadding,
                  AppSpacing.lg,
                  AppSpacing.screenPadding,
                  AppSpacing.md,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _greeting(),
                            style: AppTextStyles.greeting,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _firstName(),
                            style: AppTextStyles.h1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    // Hide amounts (privacy mode)
                    Consumer(
                      builder: (context, ref, _) {
                        final hidden = ref.watch(hideAmountsProvider);
                        return IconButton(
                          tooltip: hidden ? 'Show amounts' : 'Hide amounts',
                          icon: Icon(
                            hidden ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                            color: AppColors.primaryNavy,
                          ),
                          onPressed: () => ref.read(hideAmountsProvider.notifier).state = !hidden,
                        );
                      },
                    ),
                    // AI Assistant Sparkle Button
                    GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const SpendlyAiChatScreen(),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF0D1B3E), Color(0xFF3D7FE8)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.accent.withValues(alpha: 0.3),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.auto_awesome_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                    ),
                    // Avatar — taps to Profile
                    GestureDetector(
                      onTap: widget.onProfileTap,
                      child: CircleAvatar(
                        radius: 22,
                        backgroundColor: AppColors.inputFill,
                        backgroundImage: widget.user.photoURL != null
                            ? NetworkImage(widget.user.photoURL!)
                            : null,
                        child: widget.user.photoURL == null
                            ? Text(
                                _firstName().isNotEmpty
                                    ? _firstName()[0].toUpperCase()
                                    : 'U',
                                style: AppTextStyles.h3.copyWith(
                                  color: AppColors.accent,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
  
            // ── Balance Card ──────────────────────────
            SliverToBoxAdapter(
              child: BalanceCard(user: widget.user),
            ),

            // ── Review inbox banner (only when something needs a look) ──
            const SliverToBoxAdapter(child: _ReviewBanner()),

            // ── Net worth ─────────────────────────────
            const SliverToBoxAdapter(child: NetWorthCard()),
  
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),

            // ── Accounts Carousel ─────────────────────
            const SliverToBoxAdapter(
              child: AccountsCarousel(),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
  
            // ── Quick Actions ─────────────────────────
            SliverToBoxAdapter(
              child: QuickActions(
                onAiChat: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SpendlyAiChatScreen(),
                  ),
                ),
                onAddExpense: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const AddExpenseSheet(),
                ),
                onAddCashSpend: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const AddExpenseSheet(
                    prefilledMethod: 'cash',
                  ),
                ),
                onScanSms: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const SmsScanSheet(),
                ),
                onAddLoan: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const AddLoanSheet(),
                ),
                onAddInvestment: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const AddInvestmentSheet(),
                ),
                onExport: () => _handleExport(context),
              ),
            ),

  
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
  
            // ── Recent Transactions header ─────────────
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Recent Transactions', style: AppTextStyles.h2),
                    GestureDetector(
                      onTap: widget.onSeeAll,
                      child: Text(
                        'See all',
                        style: AppTextStyles.label.copyWith(
                          color: AppColors.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
  
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),

          // ── Transactions list ─────────────────────
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.symmetric(
                horizontal: AppSpacing.screenPadding,
              ),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: () {
                final expenses = expensesAsync.valueOrNull;
                if (expenses != null) {
                  if (expenses.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(AppSpacing.xl),
                      child: Column(
                        children: [
                          const Icon(Icons.receipt_long_rounded, size: 36, color: AppColors.mutedText),
                          const SizedBox(height: AppSpacing.sm),
                          Text('No transactions yet', style: AppTextStyles.h3),
                          const SizedBox(height: 4),
                          Text(
                            'Tap + to add your first expense',
                            style: AppTextStyles.caption,
                          ),
                        ],
                      ),
                    );
                  }
                  final recent = expenses.take(5).toList();
                  return Column(
                    children: [
                      for (int i = 0; i < recent.length; i++) ...[
                        TransactionTile(
                          expense: recent[i],
                          onTap: () => showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => AddExpenseSheet(expense: recent[i]),
                          ),
                        ),
                        if (i < recent.length - 1)
                          const Divider(
                            height: 1,
                            indent: AppSpacing.screenPadding + 44 + AppSpacing.md,
                            endIndent: AppSpacing.screenPadding,
                            color: AppColors.borderLight,
                          ),
                      ]
                    ],
                  );
                }
                if (expensesAsync.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Text('Could not load transactions',
                        style: AppTextStyles.bodySmall),
                  );
                }
                return const Padding(
                  padding: EdgeInsets.all(AppSpacing.xl),
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppColors.accent,
                      strokeWidth: 2,
                    ),
                  ),
                );
              }(),
            ),
          ),

          // ── Bottom padding for nav bar ─────────────
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ],
      ),
    ),
  );
}
}

/// "N transactions to review" shortcut into the review inbox.
class _ReviewBanner extends ConsumerWidget {
  const _ReviewBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(reviewQueueProvider).length;
    if (count == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, AppSpacing.md, AppSpacing.screenPadding, 0),
      child: Material(
        color: AppColors.accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ReviewInboxScreen()),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12),
            child: Row(
              children: [
                const Icon(Icons.inbox_rounded, color: AppColors.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '$count transaction${count == 1 ? '' : 's'} to review',
                    style: AppTextStyles.labelBold,
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
