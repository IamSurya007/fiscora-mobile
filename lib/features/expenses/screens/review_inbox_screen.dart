import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../../../core/widgets/transaction_tile.dart';
import '../../accounts/services/account_providers.dart';
import '../models/expense_model.dart';
import '../services/expense_providers.dart';
import '../widgets/delete_with_undo.dart';

/// Auto-captured transactions waiting for a decision. Swipe right to keep,
/// left to delete, or open a row for the same as buttons. Recategorising
/// offers to update every matching capture and remembers the merchant.
class ReviewInboxScreen extends ConsumerWidget {
  const ReviewInboxScreen({super.key});

  Future<void> _approve(BuildContext context, WidgetRef ref, List<Expense> expenses) async {
    try {
      await ref.read(expenseNotifierProvider.notifier).approveExpenses([for (final e in expenses) e.id]);
    } catch (e) {
      if (context.mounted) showAppToast(context, "Couldn't save that. Try again.");
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(expensesStreamProvider);
    final queue = ref.watch(reviewQueueProvider);

    return PushedPage(
      title: queue.isEmpty ? 'To review' : 'To review (${queue.length})',
      actions: [
        if (queue.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TextButton(
              onPressed: () async {
                final n = queue.length;
                final ok = await confirmDialog(
                  context,
                  title: 'Approve all?',
                  message: n == 1
                      ? 'Keep the captured transaction as it is.'
                      : 'Keep all $n captured transactions as they are.',
                  confirmLabel: 'Approve all',
                  danger: false,
                );
                if (ok && context.mounted) await _approve(context, ref, queue);
              },
              child: const Text('Approve all'),
            ),
          ),
      ],
      body: !async.hasValue
          ? (async.hasError
              ? PageMessage.error(
                  title: "Couldn't load your transactions.",
                  onAction: () => ref.invalidate(expensesStreamProvider),
                )
              : const SkeletonList(hero: false))
          : queue.isEmpty
              ? const PageMessage(
                  icon: Icons.inbox_outlined,
                  title: 'All caught up',
                  message: 'New SMS transactions appear here for a quick check.',
                )
              : ListView.builder(
                  padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
                  itemCount: queue.length + 1,
                  itemBuilder: (context, i) => i == 0
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: Text(
                            'Swipe right to keep, left to delete. Tap a row for more.',
                            style: AppTextStyles.caption,
                          ),
                        )
                      : CardSlice(
                          key: ValueKey('slice-${queue[i - 1].id}'),
                          first: i == 1,
                          last: i == queue.length,
                          child: _item(context, ref, queue[i - 1]),
                        ),
                ),
    );
  }

  Widget _item(BuildContext context, WidgetRef ref, Expense expense) {
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
    final isMixed = accounts.any((a) => a.id == expense.accountId && a.ownership == 'mixed');
    return Dismissible(
      key: ValueKey('review-${expense.id}'),
      background: _keepBackground(),
      secondaryBackground: deleteSwipeBackground(),
      onDismissed: (direction) => direction == DismissDirection.startToEnd
          ? _approve(context, ref, [expense])
          : deleteWithUndo(context, ref, expense),
      child: TransactionTile(
        expense: expense,
        showDate: true,
        // Captures from a mixed account: one tap files it and approves it.
        footer: isMixed
            ? Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.rowIndent, 0, AppSpacing.cardPadding, 8),
                child: Wrap(
                  spacing: 8,
                  children: [_scope(context, ref, expense, 'personal', 'Personal'), _scope(context, ref, expense, 'business', 'Business')],
                ),
              )
            : null,
      ),
    );
  }

  Widget _scope(BuildContext context, WidgetRef ref, Expense expense, String scope, String label) => OutlinedButton(
        key: ValueKey('scope-$scope-${expense.id}'),
        style: smallButton,
        onPressed: () async {
          final ok = await ref
              .read(expenseNotifierProvider.notifier)
              .updateExpense(expense.copyWith(scope: scope, needsReview: false));
          if (!ok && context.mounted) showAppToast(context, "Couldn't save that. Try again.");
        },
        child: Text(label),
      );

  Widget _keepBackground() => Container(
        color: AppColors.incomeGreen,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_outlined, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text('Keep', style: AppTextStyles.buttonText.copyWith(color: Colors.white)),
          ],
        ),
      );
}
