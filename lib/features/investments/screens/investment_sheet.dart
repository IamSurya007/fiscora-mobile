import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../investment_facts.dart';
import '../models/investment_model.dart';
import '../services/investment_providers.dart';
import 'add_investment_sheet.dart';
import 'investment_card.dart';
import 'investment_value_sheet.dart';

/// Everything about one investment.
class InvestmentSheet extends ConsumerStatefulWidget {
  final Investment investment;
  const InvestmentSheet({super.key, required this.investment});

  @override
  ConsumerState<InvestmentSheet> createState() => _InvestmentSheetState();
}

class _InvestmentSheetState extends ConsumerState<InvestmentSheet> {
  String? _error;

  Future<void> _delete(Investment i) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete ${i.name}?',
      message: "The investment will be deleted. This can't be undone.",
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    final done = await ref.read(investmentNotifierProvider.notifier).deleteInvestment(i.id);
    if (!mounted) return;
    done ? Navigator.pop(context) : setState(() => _error = "Couldn't delete the investment. Try again.");
  }

  void _open(WidgetBuilder form) {
    final nav = Navigator.of(context)..pop();
    showAppSheet(nav.context, form);
  }

  @override
  Widget build(BuildContext context) {
    final i = (ref.watch(investmentsStreamProvider).valueOrNull ?? const <Investment>[])
            .where((x) => x.id == widget.investment.id)
            .firstOrNull ??
        widget.investment;
    final money = ref.watch(moneyProvider);
    final head = i.headline;
    final known = i.knownMaturityAmount;
    final rate = i.estimateRate;
    final hasValue = i.currentValue != null;
    void edit() => _open((_) => AddInvestmentSheet(investment: i));

    return AppSheet(
      title: i.name,
      subtitle: i.typeLabel,
      titleAction: RowMenu(
        tooltip: 'More for ${i.name}',
        actions: [
          (label: 'Edit', onTap: edit, danger: false),
          (label: 'Delete', onTap: () => _delete(i), danger: true),
        ],
      ),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[FormError(_error!), const SizedBox(height: 8)],
          if (i.isMarket)
            FilledButton(
              style: sheetButton,
              onPressed: () => _open((_) => InvestmentValueSheet(investment: i)),
              child: Text(hasValue ? 'Update value' : 'Add value'),
            )
          else
            OutlinedButton(style: sheetButton, onPressed: edit, child: const Text('Edit')),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmountText(money(head.amount), style: AppTextStyles.balanceLarge),
          Text(head.word == 'current value' ? 'current value, as you entered it' : head.word, style: AppTextStyles.label),
          if (i.isMatured) ...[const SizedBox(height: 8), Text(i.endText, style: AppTextStyles.bodyMedium)],
          if (!i.isMonthly && !i.isMatured) ...[
            const SizedBox(height: 12),
            ShareBar(i.timeFraction),
            const SizedBox(height: 8),
            BarCaptions(shortDate(i.startDate), shortDate(i.maturityDate)),
          ],
          const SizedBox(height: 8),
          FactLines(
            children: [
              if (i.isMonthly) ...[
                if (i.isMarket && !hasValue)
                  const FactLine('Current value', 'Not added')
                else if (head.word != 'a month')
                  FactLine('Each month', money(i.monthlyAmount)),
                FactLine('Months so far', '${i.monthsSoFar} of ${i.durationMonths}'),
                FactLine('Put in, if no month was missed', money(i.expectedPaidIn)),
                if (!i.isMarket && head.word != 'at maturity')
                  FactLine('At maturity', i.maturityAmount > 0 ? money(i.maturityAmount) : 'Not added'),
                FactLine(i.isMarket ? 'Ends' : 'Matures', shortDate(i.maturityDate)),
              ] else ...[
                if (head.word != 'deposited' && head.word != 'put in') FactLine(i.isMarket ? 'Put in' : 'Deposited', money(i.principal)),
                if (hasValue && head.word == 'current value') FactLine('Change', i.change(money)),
                if (i.isMarket && !hasValue) const FactLine('Current value', 'Not added'),
                if (!i.isMarket && head.word != 'at maturity') FactLine('At maturity', known == null ? 'Not added' : money(known)),
                if (known != null && !i.isMarket) FactLine(known < i.principal ? 'Less by then' : 'Interest by then', money((known - i.principal).abs())),
                if (!i.isMatured) FactLine('Time left', i.timeLeft),
              ],
              if (i.institution.isNotEmpty) FactLine('Bank or provider', i.institution),
            ],
          ),
          if (rate != null && !i.isMatured) ...[
            const SizedBox(height: 8),
            QuietNote(estimateText(money, i.maturityAmount, rate)),
          ],
        ],
      ),
    );
  }
}
