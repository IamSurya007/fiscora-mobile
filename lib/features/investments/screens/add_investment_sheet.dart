import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/sheet_form.dart';
import '../investment_facts.dart';
import '../investment_math.dart';
import '../models/investment_model.dart';
import '../services/investment_providers.dart';
import 'investment_card.dart';

export '../investment_facts.dart' show investmentTypes;
export '../investment_math.dart';

class AddInvestmentSheet extends ConsumerStatefulWidget {
  final Investment? investment;
  const AddInvestmentSheet({super.key, this.investment});

  @override
  ConsumerState<AddInvestmentSheet> createState() => _AddInvestmentSheetState();
}

class _AddInvestmentSheetState extends ConsumerState<AddInvestmentSheet> with SheetForm {
  final _amount = TextEditingController();
  final _name = TextEditingController();
  final _months = TextEditingController();
  final _rate = TextEditingController();
  final _maturity = TextEditingController();
  final _value = TextEditingController();
  final _institution = TextEditingController();

  String _type = 'RD';

  /// Paid in every month, or once. Comes from the record, not from its type: a
  /// fund can be either.
  bool _monthly = true;
  DateTime _start = appNow();
  bool _showMore = false;
  final _id = const Uuid().v4();
  late final String _opened;
  late final String _openedMath;

  bool get _isMarket => _type == 'SIP' || _type == 'MF';
  bool get _asksValue => (_type != 'RD' && _type != 'FD') || widget.investment?.currentValue != null;

  @override
  void initState() {
    super.initState();
    // Saving starts from the record as it is then, so keep it up to date.
    ref.listenManual(investmentsStreamProvider, (_, _) {});
    final inv = widget.investment;
    if (inv != null) {
      _type = inv.kind;
      _monthly = inv.isMonthly;
      final amount = _monthly ? inv.monthlyAmount : inv.principal;
      _amount.text = amount > 0 ? amountInput(amount) : '';
      _name.text = inv.name;
      _institution.text = inv.institution;
      _value.text = inv.currentValue == null ? '' : amountInput(inv.currentValue!);
      _maturity.text = !_monthly && inv.knownMaturityAmount != null ? amountInput(inv.maturityAmount) : '';
      _months.text = inv.durationMonths > 0 ? '${inv.durationMonths}' : '';
      _start = inv.startDate;
      final rate = _isMarket
          ? inv.estimateRate
          : investmentRate(type: _type, monthly: inv.monthlyAmount, months: inv.durationMonths, maturity: inv.maturityAmount);
      if (rate != null) _rate.text = amountRate(rate);
      _showMore = inv.institution.isNotEmpty;
    }
    _openedMath = _math();
    _opened = _snapshot();
  }

  @override
  void dispose() {
    for (final c in [_amount, _name, _months, _rate, _maturity, _value, _institution]) {
      c.dispose();
    }
    super.dispose();
  }

  /// What the maturity amount is worked out from.
  String _math() => [_type, _monthly, _amount.text, _maturity.text, _months.text, _rate.text].join('|');
  String _snapshot() => [_math(), _name.text, _institution.text, _value.text, _start].join('|');

  int get _duration => int.tryParse(_months.text.trim()) ?? 0;

  /// What a monthly plan comes to. A recurring deposit counts on 7% when no
  /// rate is given; for a SIP or fund that would be a guess, so there is none.
  double _planTotal(double monthly) {
    final typed = _rate.text.trim().isEmpty ? null : parseRate(_rate.text);
    final rate = typed ?? (_isMarket ? 0 : 7);
    return investmentMaturityValue(type: _type, monthly: monthly, months: _duration, annualRatePct: rate.toDouble());
  }

  Future<void> _pickType() async {
    final picked = await pickOption<String>(
      context,
      title: 'Type',
      selected: _type,
      options: [for (final e in investmentTypes.entries) PickOption(e.key, e.value)],
    );
    if (picked == null || !mounted || picked.value == _type) return;
    setState(() {
      _type = picked.value;
      if (_type != 'MF') _monthly = _type == 'RD' || _type == 'SIP';
    });
  }

  Future<void> _save() async {
    if (saving) return;
    final amount = parseAmount(_amount.text) ?? 0;
    final value = !_asksValue || _value.text.trim().isEmpty ? null : parseAmount(_value.text);
    final typedMaturity = _maturity.text.trim().isEmpty ? 0.0 : parseAmount(_maturity.text);
    final ok = check({
      if (amount <= 0) 'amount': 'Enter an amount, such as 5,000',
      if (_name.text.trim().isEmpty) 'name': 'Enter a name',
      if (_duration <= 0 || _duration > 600) 'months': 'Enter 1 to 600 months',
      if (_monthly && _rate.text.trim().isNotEmpty && parseRate(_rate.text) == null) 'rate': 'Enter a rate, such as 7.5',
      if (!_monthly && typedMaturity == null) 'maturity': 'Enter an amount, or leave it empty',
      if (_asksValue && _value.text.trim().isNotEmpty && value == null) 'value': 'Enter an amount, or leave it empty',
    });
    if (!ok) return;

    final old = widget.investment == null ? null : liveInvestment(ref, widget.investment!);
    final double principal, maturity;
    if (old != null && _math() == _openedMath) {
      // Renaming must not recalculate figures that were set elsewhere.
      principal = old.principal;
      maturity = old.maturityAmount;
    } else if (_monthly) {
      principal = amount * _duration;
      maturity = _planTotal(amount);
    } else {
      principal = amount;
      maturity = typedMaturity! > 0 ? typedMaturity : amount;
    }
    final day = ist(_start);
    final end = addMonthsClamped(DateTime(day.year, day.month, day.day), _duration);
    final sameDates = old != null && old.startDate == _start && old.durationMonths == _duration;
    final investment = Investment(
      id: old?.id ?? _id,
      type: _type,
      name: _name.text.trim(),
      monthlyAmount: _monthly ? amount : 0,
      principal: principal,
      maturityAmount: maturity,
      durationMonths: _duration,
      startDate: _start,
      maturityDate: sameDates ? old.maturityDate : fromIst(end.year, end.month, end.day),
      institution: _institution.text.trim(),
      // Empty means there is none, also when there was one before.
      currentValue: value,
    );
    final notifier = ref.read(investmentNotifierProvider.notifier);
    if (await store(() => old != null ? notifier.updateInvestment(investment) : notifier.addInvestment(investment)) &&
        mounted) {
      showAppToast(context, old != null ? 'Investment updated' : 'Investment added');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final monthsField = at(
      'months',
      AppTextField(
        label: 'Months',
        controller: _months,
        focusNode: focusOf('months'),
        hint: 'Such as 12',
        keyboardType: TextInputType.number,
        formatters: [FilteringTextInputFormatter.digitsOnly],
        error: errors['months'],
        onChanged: changed('months'),
      ),
    );
    final startField = SelectField.date(
      label: 'Start date',
      value: shortDate(_start),
      onTap: () async {
        final picked = await pickDay(context, initial: _start, last: DateTime(2100));
        if (picked != null && mounted) setState(() => _start = picked);
      },
    );
    final money = ref.watch(moneyProvider);
    final rate = parseRate(_rate.text) ?? 0;
    final plan = _monthly && _duration <= 600 ? _planTotal(parseAmount(_amount.text) ?? 0) : 0.0;

    return AppSheet(
      title: widget.investment != null ? 'Edit investment' : 'Add investment',
      busy: saving,
      isDirty: () => _snapshot() != _opened,
      footer: footer(onSave: _save, label: widget.investment != null ? 'Save changes' : 'Save'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectField(label: 'Type', value: investmentTypes[_type] ?? _type, onTap: _pickType),
          if (_type == 'MF') ...[
            const SizedBox(height: 8),
            AppSegmented(
              options: const [(true, 'Monthly'), (false, 'One-time')],
              selected: _monthly,
              onChanged: (v) => setState(() => _monthly = v),
            ),
          ],
          at(
            'amount',
            AmountField(
              controller: _amount,
              label: _monthly ? 'Amount each month in rupees' : 'Amount in rupees',
              helper: _monthly ? 'Each month' : null,
              focusNode: focusOf('amount'),
              autofocus: widget.investment == null,
              error: errors['amount'],
              onChanged: changed('amount'),
            ),
          ),
          fieldGap,
          at(
            'name',
            AppTextField(
              label: 'Name',
              controller: _name,
              focusNode: focusOf('name'),
              hint: _isMarket ? 'Such as Flexi cap fund' : 'Such as SBI deposit',
              capitalization: TextCapitalization.sentences,
              error: errors['name'],
              onChanged: changed('name'),
            ),
          ),
          fieldGap,
          FieldPair(
            monthsField,
            _monthly
                ? at(
                    'rate',
                    AppTextField(
                      label: _isMarket ? 'Expected rate' : 'Interest rate',
                      controller: _rate,
                      focusNode: focusOf('rate'),
                      suffix: '% a year',
                      helper: _isMarket ? 'No estimate if left empty.' : '7% if left empty.',
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      error: errors['rate'],
                      onChanged: changed('rate'),
                    ),
                  )
                : at(
                    'maturity',
                    AppTextField.amount(
                      label: 'Maturity amount',
                      controller: _maturity,
                      focusNode: focusOf('maturity'),
                      optional: true,
                      hint: '',
                      error: errors['maturity'],
                      onChanged: changed('maturity'),
                    ),
                  ),
          ),
          fieldGap,
          if (_asksValue)
            FieldPair(
              startField,
              at(
                'value',
                AppTextField.amount(
                  label: 'Current value',
                  controller: _value,
                  focusNode: focusOf('value'),
                  optional: true,
                  hint: '',
                  error: errors['value'],
                  textInputAction: TextInputAction.done,
                  onChanged: changed('value'),
                ),
              ),
            )
          else
            startField,
          if (plan > 0 && (!_isMarket || rate > 0)) ...[
            const SizedBox(height: 14),
            QuietNote(_isMarket ? estimateText(money, plan, rate) : 'At maturity: ${money(plan.round())}'),
          ],
          const SizedBox(height: 4),
          MoreDetails(open: _showMore, onTap: () => setState(() => _showMore = !_showMore)),
          if (_showMore)
            AppTextField(
              label: 'Bank or provider',
              controller: _institution,
              optional: true,
              hint: 'Such as SBI',
              capitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
            ),
        ],
      ),
    );
  }
}
