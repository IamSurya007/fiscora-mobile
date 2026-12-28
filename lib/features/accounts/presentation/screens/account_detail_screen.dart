import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_spacing.dart';
import '../../../../core/constants/app_text_styles.dart';
import '../../../../core/constants/app_theme.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/services/amount_privacy.dart';
import '../../../../core/services/sms_account_resolver.dart';
import '../../../../core/widgets/amount_text.dart';
import '../../../../core/widgets/app_dialogs.dart';
import '../../../../core/widgets/app_sheet.dart';
import '../../../../core/widgets/page_parts.dart';
import '../../../../core/widgets/section_card.dart';
import '../../../../core/widgets/transaction_tile.dart';
import '../../../expenses/services/expense_providers.dart';
import '../../../expenses/services/pending_deletes.dart';
import '../../../expenses/widgets/transaction_days.dart';
import '../../models/account_model.dart';
import '../../services/account_providers.dart';
import '../widgets/adjust_balance_sheet.dart';
import 'add_edit_account_sheet.dart';

class AccountDetailScreen extends ConsumerWidget {
  final Account account;

  const AccountDetailScreen({super.key, required this.account});

  /// Removes the account. Its transactions are either deleted (an account
  /// detected from someone else's SMS) or moved to the Unassigned account.
  /// An SMS-detected account stays removed: later SMS for it are skipped.
  Future<void> _confirmRemove(BuildContext context, WidgetRef ref, Account live) async {
    final expenseRepo = ref.read(expenseRepositoryProvider);
    final accountRepo = ref.read(accountRepositoryProvider);
    final all = ref.read(expensesStreamProvider).valueOrNull ?? const [];
    final pending = ref.read(pendingDeletesProvider);
    final own = all.where((e) => e.accountId == live.id && !pending.contains(e.id)).toList();
    final fromSms = live.id.startsWith('sms_acc_') || live.id == SmsAccountResolver.unassignedId;
    final n = own.length;
    final txnText = n == 0 ? 'It has no transactions.' : n == 1 ? '1 transaction is recorded on it.' : '$n transactions are recorded on it.';

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AppDialog(
        title: 'Remove ${live.name}?',
        message: '$txnText'
          '${fromSms ? '\n\nFiscora won\'t create this account from SMS again.' : ''}',
        actions: [
          OutlinedButton(autofocus: true, onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (n > 0 && live.id != SmsAccountResolver.unassignedId)
            TextButton(onPressed: () => Navigator.pop(ctx, 'keep'), child: const Text('Keep transactions')),
          TextButton(
            style: dangerTextButton,
            onPressed: () => Navigator.pop(ctx, 'delete'),
            child: Text(n > 0 ? 'Delete with transactions' : 'Remove'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    // A delete still waiting for its Undo goes first, not after the account:
    // by then it could take back what a restore brought.
    if (!await ref.read(pendingDeletesProvider.notifier).commit()) {
      if (context.mounted) showAppToast(context, "Couldn't remove ${live.name}. Try again.");
      return;
    }

    if (choice == 'keep') {
      // Move them to the Unassigned account so the user can re-file them.
      final accounts = await accountRepo.getAccounts();
      String? target = accounts.any((a) => a.id == SmsAccountResolver.unassignedId)
          ? SmsAccountResolver.unassignedId
          : null;
      if (target == null && !await accountRepo.isRemoved(SmsAccountResolver.unassignedId)) {
        await accountRepo.addAccount(Account(
          id: SmsAccountResolver.unassignedId,
          name: SmsAccountResolver.unassignedName,
          type: AccountType.bank_account,
          currentBalance: 0,
          colorValue: AccountType.other.defaultColor.toARGB32(),
          createdAt: DateTime.now(),
        ));
        target = SmsAccountResolver.unassignedId;
      }
      target ??= accounts.where((a) => a.id != live.id && !a.isCreditCard).firstOrNull?.id;
      if (target == null) {
        if (context.mounted) {
          showAppToast(context, 'Add another account first to move these transactions to.');
        }
        return;
      }
      for (final e in own) {
        await expenseRepo.updateExpense(e.copyWith(accountId: target));
      }
    } else {
      for (final e in own) {
        await expenseRepo.deleteExpense(e.id);
      }
    }
    await accountRepo.deleteAccount(live.id);
    if (context.mounted) {
      showAppToast(context, '${live.name} removed');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(visibleAccountsProvider).valueOrNull;
    final found = accounts?.where((a) => a.id == account.id).firstOrNull;
    // Removed while open, here or on another device.
    if (accounts != null && found == null) {
      return PushedPage(
        title: account.name,
        body: PageMessage(
          icon: Icons.account_balance_outlined,
          title: 'This account was removed',
          message: 'You can add it again from Home.',
          actionLabel: 'Go back',
          onAction: () => Navigator.maybePop(context),
        ),
      );
    }
    final live = found ?? account;
    return PushedPage(
      title: live.name,
      actions: [
        IconButton(
          tooltip: 'Edit account',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => showAppSheet(context, (_) => AddEditAccountSheet(account: live)),
        ),
        RowMenu(
          tooltip: 'More for ${live.name}',
          actions: [(label: 'Remove account', onTap: () => _confirmRemove(context, ref, live), danger: true)],
        ),
      ],
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _summary(context, ref, live)),
          _transactions(context, ref, live),
          SliverToBoxAdapter(child: SizedBox(height: pageEnd(context))),
        ],
      ),
    );
  }

  Widget _summary(BuildContext context, WidgetRef ref, Account live) {
    final money = ref.watch(moneyProvider);
    // Accounts made from SMS use the bank as their name too.
    final bank = live.institution.isNotEmpty && live.institution != live.name ? live.institution : null;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: AppCard(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: HeroAmount(
                    label: live.isInCredit
                        ? 'In credit'
                        : live.isCreditCard
                            ? 'Amount owed'
                            : 'Balance',
                    value: live.isBalanceUnknown ? 'Not known yet' : money(live.shownBalance),
                    caption: [live.type.displayName, if (bank != null) bank].join(', '),
                  ),
                ),
                Transform.translate(
                  offset: const Offset(12, 12),
                  child: TextButton(
                    onPressed: () => showAppSheet(context, (_) => AdjustBalanceSheet(account: live)),
                    child: Text(live.isBalanceUnknown ? 'Set balance' : 'Adjust'),
                  ),
                ),
              ],
            ),
            if (live.isCreditCard && live.creditLimit > 0) ...[
              const SizedBox(height: 12),
              ShareBar(
                money.hidden ? null : live.currentBalance / live.creditLimit,
                over: live.currentBalance > live.creditLimit,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: AmountText('Available ${money(live.availableCredit)}', style: AppTextStyles.caption)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: AmountText(
                      'Limit ${money(live.creditLimit)}',
                      alignment: Alignment.centerRight,
                      style: AppTextStyles.caption,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _transactions(BuildContext context, WidgetRef ref, Account live) {
    final async = ref.watch(visibleExpensesProvider);
    final all = async.valueOrNull;
    if (all == null) {
      return SliverToBoxAdapter(
        child: async.hasError
            ? PageMessage.error(
                title: "Couldn't load the transactions.",
                onAction: () => ref.invalidate(expensesStreamProvider),
                inCard: true,
              )
            : const SkeletonList(hero: false),
      );
    }
    // Both sides of a transfer change this balance.
    final own = all.where((e) => e.accountId == live.id || e.transferAccountId == live.id).toList();
    if (own.isEmpty) {
      return const SliverToBoxAdapter(
        child: PageMessage(
          icon: Icons.receipt_long_outlined,
          title: 'No transactions yet',
          message: 'Transactions on this account show up here.',
          inCard: true,
        ),
      );
    }
    return TransactionDays(
      expenses: own,
      itemBuilder: (context, e) => TransactionTile(expense: e),
    );
  }
}
