import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../investment_facts.dart';
import '../models/investment_model.dart';
import 'investment_sheet.dart';
import 'investment_value_sheet.dart';

/// The words of an investment that its card and its sheet share.
extension InvestmentWords on Investment {
  IconData get icon => switch (kind) {
        'FD' || 'PPF' => Icons.lock_outlined,
        'RD' => Icons.calendar_today_outlined,
        'SIP' || 'MF' => Icons.trending_up_outlined,
        _ => Icons.inventory_2_outlined,
      };

  /// The number that is really known, and what it is.
  ({double amount, String word}) get headline {
    final value = currentValue;
    if (isMatured && !isMarket) {
      if (maturityAmount > 0) return (amount: maturityAmount, word: 'at maturity');
      if (value != null) return (amount: value, word: 'current value');
      return (amount: isMonthly ? monthlyAmount : principal, word: isMonthly ? 'a month' : 'deposited');
    }
    return switch (layout) {
      InvestmentCase.deposit => (amount: principal, word: isMarket ? 'put in' : 'deposited'),
      InvestmentCase.oneTimeValue => (amount: value!, word: 'current value'),
      InvestmentCase.recurringDeposit => (amount: monthlyAmount, word: 'a month'),
      InvestmentCase.plan => value != null ? (amount: value, word: 'current value') : (amount: monthlyAmount, word: 'a month'),
    };
  }

  /// A SIP or fund asks for its value; a deposit pays what was agreed.
  bool get asksValue => isMarket && currentValue == null && !isMatured;

  /// "Up ₹11,500 on ₹60,000". Only for one payment: what really went into a
  /// monthly plan is not recorded.
  String change(Money money) {
    final by = ((currentValue! - principal) * 100).round() / 100;
    if (by == 0) return 'Same as you put in';
    return '${by > 0 ? 'Up' : 'Down'} ${money(by.abs())} on ${money(principal)}';
  }

  String get endText {
    final day = shortDate(maturityDate);
    return isMarket ? 'Ended on $day.' : 'Matured on $day. Check that it reached your account.';
  }

  String get progressText => daysLeft <= 30
      ? 'Matures in $daysLeft day${daysLeft == 1 ? '' : 's'}'
      : isMonthly
          ? 'Month $monthsSoFar of $durationMonths'
          : '$timeLeft left';

  /// At the right under the bar.
  String? sideText(Money money) => switch (layout) {
        InvestmentCase.oneTimeValue => change(money),
        InvestmentCase.plan => currentValue == null ? null : '${money(monthlyAmount)} a month',
        InvestmentCase.recurringDeposit =>
          maturityAmount > 0 ? '${money(maturityAmount)} at maturity' : 'No maturity amount',
        InvestmentCase.deposit => isMarket
            ? null
            : knownMaturityAmount == null
                ? 'No maturity amount'
                : '${money(knownMaturityAmount!)} at maturity',
      };
}

/// An investment: the number that is really known, and how far along it is.
class InvestmentCard extends ConsumerWidget {
  final Investment investment;
  const InvestmentCard({super.key, required this.investment});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final i = investment;
    final money = ref.watch(moneyProvider);
    final head = i.headline;
    final amount = money(head.amount);
    final side = i.isMatured ? null : i.sideText(money);
    final soon = !i.isMatured && i.daysLeft <= 30;

    return ItemCard(
      onTap: () => showAppSheet(context, (_) => InvestmentSheet(investment: i)),
      spoken: [
        i.name,
        i.typeLabel,
        head.word == 'current value' ? 'current value $amount' : '$amount ${head.word}',
        i.isMatured ? i.endText : i.progressText.replaceFirst('Month', 'month'),
        if (side != null) side,
        if (i.asksValue) 'no current value yet',
      ].join(', '),
      leading: IconBox(icon: i.icon),
      name: i.name,
      caption: i.typeLabel,
      amount: amount,
      note: head.word,
      // Time, not money: it stays when amounts are hidden.
      bar: i.isMatured ? null : ShareBar(i.timeFraction),
      captions: i.isMatured
          ? Text(i.endText, style: AppTextStyles.label.copyWith(color: AppColors.primaryNavy))
          : BarCaptions(
              i.progressText,
              side,
              startStyle: soon ? AppTextStyles.captionMedium.copyWith(color: AppColors.primaryNavy) : null,
            ),
      step: i.asksValue
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('No current value yet', style: AppTextStyles.label),
            )
          : null,
      button: i.asksValue
          ? OutlinedButton(
              style: smallButton,
              onPressed: () => showAppSheet(context, (_) => InvestmentValueSheet(investment: i)),
              child: const Text('Add value'),
            )
          : null,
    );
  }
}

/// "Estimate at the end: ₹23,23,391, if it grew 12% every year..."
String estimateText(Money money, double amount, double rate) =>
    'Estimate at the end: ${money(amount.round())}, if it grew ${amountRate(rate)}% every year. Real returns go up and down.';
