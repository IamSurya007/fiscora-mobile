import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_text_styles.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/sheet_form.dart';
import '../models/investment_model.dart';
import '../services/investment_providers.dart';

/// What a SIP or fund is worth now, as the fund's own app or statement says.
class InvestmentValueSheet extends ConsumerStatefulWidget {
  final Investment investment;
  const InvestmentValueSheet({super.key, required this.investment});

  @override
  ConsumerState<InvestmentValueSheet> createState() => _InvestmentValueSheetState();
}

class _InvestmentValueSheetState extends ConsumerState<InvestmentValueSheet> with SheetForm {
  late final String _opened =
      widget.investment.currentValue == null ? '' : amountInput(widget.investment.currentValue!);
  late final _value = TextEditingController(text: _opened);

  @override
  void initState() {
    super.initState();
    // Saving starts from the record as it is then, so keep it up to date.
    ref.listenManual(investmentsStreamProvider, (_, _) {});
  }

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    final value = parseAmount(_value.text);
    if (!check({if (value == null) 'value': 'Enter an amount, such as 5,000'})) return;
    final ok = await store(() => ref
        .read(investmentNotifierProvider.notifier)
        .updateInvestment(liveInvestment(ref, widget.investment).copyWith(currentValue: () => value)));
    if (!ok || !mounted) return;
    showAppToast(context, 'Current value saved');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
        title: widget.investment.currentValue == null ? 'Add value' : 'Update value',
        busy: saving,
        isDirty: () => _value.text != _opened,
        footer: footer(onSave: _save),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.investment.name, style: AppTextStyles.label),
            fieldGap,
            at(
              'value',
              AppTextField.amount(
                label: 'Current value',
                controller: _value,
                focusNode: focusOf('value'),
                autofocus: true,
                helper: 'The latest value from your statement or app.',
                textInputAction: TextInputAction.done,
                error: errors['value'],
                onChanged: changed('value'),
              ),
            ),
          ],
        ),
      );
}
