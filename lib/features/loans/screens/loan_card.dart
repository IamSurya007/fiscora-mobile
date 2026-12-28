import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../models/loan_model.dart';
import 'loan_sheet.dart';
import 'record_repayment_sheet.dart';

/// The words of a loan that its card and its sheet share.
extension LoanWords on Loan {
  bool get isTaken => type == 'taken';

  /// "paid" for money borrowed, "received" for money lent.
  String get paidWord => isTaken ? 'paid' : 'received';
  String get recordLabel => isTaken ? 'Record repayment' : 'Record money received';

  int get emisPaid {
    final next = nextEmi;
    return next == null ? schedule.length : next.month - 1;
  }

  String get caption => isPaid
      ? (isTaken ? 'You borrowed this' : 'You lent this')
      : schedule.isNotEmpty
          ? '$emisPaid of ${schedule.length} EMIs paid'
          : interestRate > 0
              ? '${amountRate(interestRate)}% a year'
              : 'No interest';

  /// What to do next. [urgent] is red.
  ({String text, String? detail, bool urgent}) nextStep(Money money) {
    final due = nextDueDate;
    if (due == null) return (text: 'No due date', detail: null, urgent: false);
    final late = lateEmis;
    if (late.length > 1) {
      return (
        text: '${late.length} EMIs due since ${shortDate(Loan.dueInstant(late.first))}',
        detail: '${money(dueUpTo(late.last))} in all',
        urgent: true,
      );
    }
    final next = nextEmi;
    final rest = next == null ? 0.0 : dueUpTo(next);
    return (
      text: dueLabel(due),
      detail: next == null
          ? null
          // Part of it may be paid already.
          : rest < next.emi
              ? '${money(rest)} left of EMI ${money(next.emi)}'
              : 'EMI ${money(next.emi)}',
      urgent: isOverdue,
    );
  }

  /// The button shows when money is late or due within a week.
  bool get showsRecord {
    final due = nextDueDate;
    return !isPaid && due != null && daysUntil(due) <= 7;
  }

  /// What the loan came to, once it is closed.
  double get closedAmount => totalPaid > totalPayable ? totalPaid : totalPayable;
}

/// A loan: what is left, how far along it is, and what to do next.
class LoanCard extends ConsumerWidget {
  final Loan loan;
  const LoanCard({super.key, required this.loan});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final paid = loan.totalPaid;
    final amount = money(loan.isPaid ? loan.closedAmount : loan.outstanding);
    final step = loan.isPaid ? null : loan.nextStep(money);
    final showsPaid = !loan.isPaid && paid > 0;

    return ItemCard(
      onTap: () => showAppSheet(context, (_) => LoanSheet(loan: loan)),
      spoken: loan.isPaid
          ? '${loan.name}, ${loan.caption}, $amount, paid'
          : [
              loan.name,
              '${loan.isTaken ? 'you owe' : 'owes you'} $amount',
              loan.caption,
              if (showsPaid) '${money(paid)} ${loan.paidWord}',
              if (step!.detail != null) step.detail!,
              step.text.replaceFirst('Overdue', 'overdue').replaceFirst('Due', 'due'),
            ].join(', '),
      leading: IconBox(letter: initialOf(loan.name)),
      name: loan.name,
      caption: loan.caption,
      amount: amount,
      amountColor: loan.isPaid ? AppColors.textSecondary : null,
      note: loan.isPaid ? 'paid' : 'left',
      bar: showsPaid ? ShareBar(money.hidden ? null : loan.repaidFraction) : null,
      captions: showsPaid ? BarCaptions('${money(paid)} ${loan.paidWord}', 'of ${money(loan.totalPayable)}') : null,
      step: step == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    step.text,
                    style: (step.urgent ? AppTextStyles.labelMedium : AppTextStyles.label).copyWith(
                      color: step.urgent
                          ? AppColors.expenseRed
                          : loan.nextDueDate == null
                              ? null
                              : AppColors.primaryNavy,
                    ),
                  ),
                  if (step.detail != null) PrivateText(step.detail!, style: AppTextStyles.caption),
                ],
              ),
            ),
      button: loan.showsRecord
          ? OutlinedButton(
              style: smallButton,
              onPressed: () => showAppSheet(context, (_) => RecordRepaymentSheet(loan: loan)),
              child: Text(loan.recordLabel),
            )
          : null,
    );
  }
}
