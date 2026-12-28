import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/accounts/services/account_providers.dart';
import '../../features/categories/services/category_providers.dart';
import '../../features/categories/widgets/category_icon.dart';
import '../../features/expenses/models/expense_model.dart';
import '../../features/expenses/models/ledger_rules.dart';
import '../../features/expenses/widgets/transaction_sheet.dart';
import '../constants/app_colors.dart';
import '../services/amount_privacy.dart';
import '../utils/dates.dart';
import 'app_row.dart';

/// Payment methods in words. Anything else (older records) is shown as it is.
String methodLabel(String method) => switch (method) {
      'upi' => 'UPI',
      '' => 'Not set',
      _ => method[0].toUpperCase() + method.substring(1).replaceAll('_', ' '),
    };

/// "HDFC Salary to ICICI Amazon Pay", or the merchant, note or category.
String transactionTitle(WidgetRef ref, Expense e) {
  if (e.transferAccountId.isNotEmpty) {
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
    String nameOf(String id, String other) => accounts.where((a) => a.id == id).firstOrNull?.name ?? other;
    return '${nameOf(e.accountId, 'Account')} to ${nameOf(e.transferAccountId, 'account')}';
  }
  final text = e.merchant.isNotEmpty
      ? e.merchant
      : e.note.isNotEmpty
          ? e.note
          : ref.watch(categoryRegistryProvider).leaf(e.categoryId, e.subcategoryId, isCredit: e.amount < 0).name;
  return maskAmountsIn(ref.watch(hideAmountsProvider), text);
}

/// The one word under the amount, when there is something to say.
String? transactionTag(Expense e) => e.needsReview
    ? 'To review'
    : !e.isCountedAsSpend && !e.isTransfer
        ? 'Not counted'
        : !e.isPersonal
            ? 'Business'
            : e.splits.isNotEmpty
                ? 'Split in ${e.splits.length}'
                : e.spreadMonths > 1
                    ? 'Over ${e.spreadMonths} months'
                    : null;

/// A transaction as a row; tapping it opens its details.
class TransactionTile extends ConsumerWidget {
  final Expense expense;

  /// For lists without day headers: the date instead of the account.
  final bool showDate;

  /// Under the row, with its own tap areas, e.g. personal or business for a
  /// captured transaction.
  final Widget? footer;

  const TransactionTile({super.key, required this.expense, this.showDate = false, this.footer});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final registry = ref.watch(categoryRegistryProvider);
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
    final account = accounts.where((a) => a.id == expense.accountId).firstOrNull?.name ?? '';

    final isCredit = expense.amount < 0;
    final isTransfer = expense.isTransfer;
    // A transfer is never "not counted" in the spend sense; it just isn't spend.
    final notCounted = !expense.isCountedAsSpend && !isTransfer;
    final quiet = notCounted || isTransfer;
    final plain = money(expense.amount.abs());
    final betweenAccounts = expense.transferAccountId.isNotEmpty;

    final category = betweenAccounts
        ? 'Transfer'
        : expense.splits.isNotEmpty
            ? {for (final l in expense.splits) registry.leaf(l.categoryId, l.subcategoryId).name}.take(2).join(', ')
            : registry.leaf(expense.categoryId, expense.subcategoryId, isCredit: isCredit).name;
    final title = transactionTitle(ref, expense);
    final tag = transactionTag(expense);
    final verb = isTransfer ? 'moved' : isCredit ? 'received' : 'spent';

    final row = AppRow(
      minHeight: 60,
      leading: ExcludeSemantics(
        child: ExpenseCategoryIcon(
          categoryId: expense.categoryId,
          subcategoryId: expense.subcategoryId,
          isCredit: isCredit,
          muted: notCounted,
        ),
      ),
      title: title,
      caption: [
        category,
        if (showDate) shortDate(expense.date) else if (!betweenAccounts && account.isNotEmpty) account,
      ].join(' · '),
      value: !money.hidden && isCredit && !quiet ? '+$plain' : plain,
      // Spending is the normal case, so only money in gets a colour.
      valueColor: quiet ? AppColors.textSecondary : isCredit ? AppColors.incomeGreen : null,
      note: tag,
      noteColor: expense.needsReview ? AppColors.warningText : null,
      spoken: [
        title,
        category,
        '$verb $plain',
        if (tag != null) tag.toLowerCase(),
        spokenDate(expense.date),
        if (!betweenAccounts && account.isNotEmpty) account,
      ].join(', '),
      onTap: () => showTransactionDetails(context, expense),
    );
    return footer == null ? row : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [row, footer!]);
  }
}
