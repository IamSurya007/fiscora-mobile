import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../models/loan_model.dart';
import '../services/loan_providers.dart';
import 'add_loan_sheet.dart';
import 'loan_card.dart';
import 'loan_schedule.dart';
import 'record_repayment_sheet.dart';

/// Everything about one loan.
class LoanSheet extends ConsumerStatefulWidget {
  final Loan loan;
  const LoanSheet({super.key, required this.loan});

  @override
  ConsumerState<LoanSheet> createState() => _LoanSheetState();
}

class _LoanSheetState extends ConsumerState<LoanSheet> {
  String? _error;

  Future<void> _togglePaid(Loan loan) async {
    // Only the status: the amounts must be there again if it is made active.
    final ok = await ref
        .read(loanNotifierProvider.notifier)
        .updateLoan(loan.copyWith(status: loan.isPaid ? 'active' : 'paid'));
    if (mounted) setState(() => _error = ok ? null : "Couldn't update the loan. Try again.");
  }

  Future<void> _delete(Loan loan) async {
    final n = loan.repayments.length;
    final ok = await confirmDialog(
      context,
      title: 'Delete ${loan.name}?',
      message: n == 0
          ? "The loan will be deleted. This can't be undone."
          : "The loan and its $n repayment${n == 1 ? '' : 's'} will be deleted. This can't be undone.",
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    final done = await ref.read(loanNotifierProvider.notifier).deleteLoan(loan.id);
    if (!mounted) return;
    done ? Navigator.pop(context) : setState(() => _error = "Couldn't delete the loan. Try again.");
  }

  void _edit(Loan loan) {
    final nav = Navigator.of(context)..pop();
    showAppSheet(nav.context, (_) => AddLoanSheet(loan: loan));
  }

  @override
  Widget build(BuildContext context) {
    final loan = (ref.watch(loansStreamProvider).valueOrNull ?? const <Loan>[])
            .where((l) => l.id == widget.loan.id)
            .firstOrNull ??
        widget.loan;
    final money = ref.watch(moneyProvider);
    final schedule = loan.schedule;
    final isEmi = schedule.isNotEmpty;
    final paid = loan.totalPaid;
    final step = loan.nextStep(money);
    final next = loan.nextEmi;
    final due = loan.nextDueDate;
    final interest = loan.totalPayable - loan.principal;
    final overdue = !loan.isPaid && step.urgent;

    return AppSheet(
      title: loan.name,
      subtitle: loan.isPaid ? loan.caption : (loan.isTaken ? 'You owe' : 'Owes you'),
      titleAction: RowMenu(
        tooltip: 'More for ${loan.name}',
        actions: [
          (label: 'Edit', onTap: () => _edit(loan), danger: false),
          (label: loan.isPaid ? 'Mark active' : 'Mark paid', onTap: () => _togglePaid(loan), danger: false),
          (label: 'Delete', onTap: () => _delete(loan), danger: true),
        ],
      ),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[FormError(_error!), const SizedBox(height: 8)],
          if (loan.isPaid)
            OutlinedButton(style: sheetButton, onPressed: () => _edit(loan), child: const Text('Edit'))
          else
            FilledButton(
              style: sheetButton,
              onPressed: () {
                final nav = Navigator.of(context)..pop();
                showAppSheet(nav.context, (_) => RecordRepaymentSheet(loan: loan));
              },
              child: Text(loan.recordLabel),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmountText(money(loan.isPaid ? loan.closedAmount : loan.outstanding), style: AppTextStyles.balanceLarge),
          Text(
            loan.isPaid
                ? 'paid'
                : overdue && !isEmi
                    ? step.text
                    : isEmi
                        ? 'left to pay, with interest'
                        : 'left',
            style: overdue && !isEmi ? AppTextStyles.labelMedium.copyWith(color: AppColors.expenseRed) : AppTextStyles.label,
          ),
          if (paid > 0 && !loan.isPaid) ...[
            const SizedBox(height: 12),
            ShareBar(money.hidden ? null : loan.repaidFraction),
            const SizedBox(height: 8),
            BarCaptions('${money(paid)} ${loan.paidWord}', 'of ${money(loan.totalPayable)}'),
          ],
          const SizedBox(height: 8),
          FactLines(
            children: [
              if (next != null && !loan.isPaid)
                FactLine(
                  'Next EMI',
                  money(loan.dueUpTo(next)),
                  note: step.text,
                  noteColor: step.urgent ? AppColors.expenseRed : null,
                ),
              FactLine(loan.isTaken ? 'Borrowed' : 'Lent', money(loan.principal)),
              if (isEmi)
                FactLine('Interest over the full term', money(interest))
              else if (loan.hasAgreedTotal)
                FactLine('Interest', money(interest))
              else if (loan.interestRate > 0 && !loan.isPaid)
                FactLine('Interest so far', money(interest)),
              if (loan.interestRate > 0)
                FactLine('Rate', '${amountRate(loan.interestRate)}% a year')
              else if (!loan.hasAgreedTotal)
                const FactLine('Interest', 'None'),
              if (isEmi) FactLine('Last EMI', shortDate(Loan.dueInstant(schedule.last))),
              if (!isEmi && due != null) FactLine('Due date', shortDate(due)),
              if (!isEmi && due == null) const FactLine('Due date', 'No due date'),
              if (loan.notes.isNotEmpty) FactLine('Note', maskAmountsIn(money.hidden, loan.notes)),
              if (isEmi) LoanSchedule(loan: loan),
              if (loan.repayments.isNotEmpty) LoanRepayments(loan: loan),
            ],
          ),
        ],
      ),
    );
  }
}
