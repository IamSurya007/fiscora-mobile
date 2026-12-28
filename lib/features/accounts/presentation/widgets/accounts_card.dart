import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/amount_privacy.dart';
import '../../../../core/widgets/app_sheet.dart';
import '../../../../core/widgets/page_parts.dart';
import '../../../../core/widgets/section_card.dart';
import '../../models/account_model.dart';
import '../../services/account_providers.dart';
import '../screens/account_detail_screen.dart';
import '../screens/add_edit_account_sheet.dart';

/// Every account and card with its balance, one per row.
class AccountsCard extends ConsumerWidget {
  const AccountsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(visibleAccountsProvider);
    final accounts = async.valueOrNull;
    void add() => showAppSheet(context, (_) => const AddEditAccountSheet());

    if (accounts == null) {
      return async.hasError
          ? PageMessage.error(
              title: "Couldn't load your accounts.",
              onAction: () => ref.invalidate(accountsStreamProvider),
              inCard: true,
            )
          : const SkeletonList(rows: 2, hero: false);
    }
    if (accounts.isEmpty) {
      return PageMessage(
        icon: Icons.account_balance_outlined,
        title: 'No accounts yet',
        message: 'Add a bank account, card or wallet to track its balance.',
        actionLabel: 'Add account',
        onAction: add,
        inCard: true,
      );
    }
    return SectionCard.rows(
      icon: Icons.account_balance_outlined,
      title: 'Accounts',
      trailing: SectionAction(label: 'Add', onTap: add),
      child: CardRows(children: [for (final a in accounts) _row(context, ref, a)]),
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, Account account) {
    final money = ref.watch(moneyProvider);
    final unknown = account.isBalanceUnknown;
    return AppRow(
      leading: IconBox(icon: account.type.icon, color: Color(account.colorValue)),
      title: account.name,
      captionLines: 3,
            caption: account.isCreditCard
          ? [
              account.isInCredit ? 'Card, in credit' : 'Card, amount owed',
              if (account.creditLimit > 0) 'Limit ${money(account.creditLimit)}',
            ].join('. ')
          : unknown
              ? 'Balance not known yet'
              : account.type.displayName,
      value: unknown ? 'Set balance' : money(account.shownBalance),
      valueColor: unknown ? AppColors.linkText : null,
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AccountDetailScreen(account: account))),
    );
  }
}
