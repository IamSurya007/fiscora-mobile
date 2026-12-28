import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_text_styles.dart';
import '../../../../core/services/amount_privacy.dart';
import '../../../../core/widgets/amount_text.dart';
import '../../../../core/widgets/section_card.dart';
import '../../services/networth_providers.dart';
import '../screens/net_worth_screen.dart';

/// Home card: net worth now, with what is owned and owed. Offline it adds up
/// the accounts on this phone.
class NetWorthCard extends ConsumerWidget {
  const NetWorthCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final remote = ref.watch(netWorthRemoteProvider);
    final data = remote.valueOrNull;
    final local = ref.watch(localNetWorthProvider);
    final summary = data?.current ?? local;
    final caption = data != null
        ? '${money(summary.assets)} owned, ${money(summary.liabilities.abs())} ${summary.liabilities < 0 ? 'in credit' : 'owed'}'
        : remote.isLoading
            ? 'Updating…'
            : 'Offline. Showing accounts on this phone only.';

    return MergeSemantics(
      child: SectionCard(
        icon: Icons.show_chart_outlined,
        title: 'Net worth',
        onTap: () {
          // Retry the server figures if the last attempt failed (offline).
          if (data == null && !remote.isLoading) ref.invalidate(netWorthRemoteProvider);
          Navigator.push(context, MaterialPageRoute(builder: (_) => const NetWorthScreen()));
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AmountText(
              money(summary.netWorth),
              style: AppTextStyles.balanceMedium.copyWith(color: summary.netWorth < 0 ? AppColors.expenseRed : null),
            ),
            const SizedBox(height: 2),
            PrivateText(caption, style: AppTextStyles.caption),
          ],
        ),
      ),
    );
  }
}
