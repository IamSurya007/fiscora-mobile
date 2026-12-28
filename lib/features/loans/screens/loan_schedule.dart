import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_row.dart';
import '../models/loan_model.dart';
import 'loan_card.dart';

/// "Repayments (20)", closed until tapped.
class LoanRepayments extends ConsumerStatefulWidget {
  final Loan loan;
  const LoanRepayments({super.key, required this.loan});

  @override
  ConsumerState<LoanRepayments> createState() => _LoanRepaymentsState();
}

class _LoanRepaymentsState extends ConsumerState<LoanRepayments> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final money = ref.watch(moneyProvider);
    final repayments = [...widget.loan.repayments]..sort((a, b) => b.date.compareTo(a.date));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpandRow(label: 'Repayments (${repayments.length})', open: _open, onTap: () => setState(() => _open = !_open)),
        if (_open)
          for (final r in repayments)
            FactLine(
              [DateFormat('d MMM yyyy').format(r.date), if (r.note.isNotEmpty) maskAmountsIn(money.hidden, r.note)].join(', '),
              money(r.amount),
            ),
      ],
    );
  }
}

/// The instalments of an EMI loan, closed until tapped. It scrolls in a box of
/// its own: a loan can have 600 of them.
class LoanSchedule extends ConsumerStatefulWidget {
  final Loan loan;
  const LoanSchedule({super.key, required this.loan});

  @override
  ConsumerState<LoanSchedule> createState() => _LoanScheduleState();
}

class _LoanScheduleState extends ConsumerState<LoanSchedule> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final schedule = widget.loan.schedule;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExpandRow(
          label: 'Schedule, ${widget.loan.emisPaid} of ${schedule.length} paid',
          open: _open,
          onTap: () => setState(() => _open = !_open),
        ),
        if (_open) _schedule(schedule, widget.loan.nextEmi, ref.watch(moneyProvider)),
      ],
    );
  }

  Widget _schedule(List<EmiScheduleRow> schedule, EmiScheduleRow? next, Money money) {
    String cell(double v) => money.hidden ? amountMask : const MoneyFormat().format(v);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row('', 'Due', 'EMI', 'Interest', 'Balance', AppTextStyles.captionMedium),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 8),
              itemCount: schedule.length,
              itemBuilder: (_, i) {
                final r = schedule[i];
                final isNext = next != null && r.month == next.month;
                final isPaid = next == null || r.month < next.month;
                return _row(
                  '${r.month}',
                  DateFormat('d MMM yy').format(r.dueDate),
                  cell(r.emi),
                  cell(r.interest),
                  cell(r.balance),
                  isNext
                      ? AppTextStyles.captionMedium.copyWith(color: AppColors.primaryNavy, fontWeight: FontWeight.w600)
                      : AppTextStyles.caption.copyWith(color: isPaid ? null : AppColors.primaryNavy),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String n, String due, String emi, String interest, String balance, TextStyle style) => MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              SizedBox(width: 24, child: AmountText(n, style: style)),
              Expanded(flex: 3, child: AmountText(due, style: style)),
              for (final (text, flex) in [(emi, 3), (interest, 3), (balance, 4)]) ...[
                const SizedBox(width: 6),
                Expanded(flex: flex, child: AmountText(text, style: style, alignment: Alignment.centerRight)),
              ],
            ],
          ),
        ),
      );
}
