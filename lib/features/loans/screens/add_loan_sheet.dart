import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_row.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/sheet_form.dart';
import '../domain/emi.dart';
import '../models/loan_model.dart';
import '../services/loan_providers.dart';

class AddLoanSheet extends ConsumerStatefulWidget {
  final Loan? loan;
  const AddLoanSheet({super.key, this.loan});

  @override
  ConsumerState<AddLoanSheet> createState() => _AddLoanSheetState();
}

class _AddLoanSheetState extends ConsumerState<AddLoanSheet> with SheetForm {
  final _principal = TextEditingController();
  final _name = TextEditingController();
  final _rate = TextEditingController();
  final _months = TextEditingController();
  final _emi = TextEditingController();
  final _day = TextEditingController();
  final _total = TextEditingController();
  final _notes = TextEditingController();

  String _type = 'taken'; // given | taken
  DateTime _startDate = appNow();
  DateTime? _repaymentDate;
  bool _isEmi = false;

  /// A calendar day, without a time zone.
  late DateTime _emiStart;
  bool _showMore = false;
  final _id = const Uuid().v4();
  late final String _opened;
  late final String _openedMath;

  @override
  void initState() {
    super.initState();
    // Saving starts from the record as it is then, so keep it up to date.
    ref.listenManual(loansStreamProvider, (_, _) {});
    final today = istToday();
    _emiStart = emiDueDate(DateTime(today.year, today.month, today.day), 1);
    final loan = widget.loan;
    if (loan != null) {
      _name.text = loan.name;
      _principal.text = amountInput(loan.principal);
      _rate.text = loan.interestRate > 0 ? amountRate(loan.interestRate) : '';
      _notes.text = loan.notes;
      _type = loan.type;
      _startDate = loan.createdAt;
      _repaymentDate = loan.repaymentDate;
      _isEmi = loan.isEmi;
      _months.text = loan.tenureMonths?.toString() ?? '';
      _emi.text = loan.emiAmount == null ? '' : amountInput(loan.emiAmount!);
      _day.text = loan.emiDayOfMonth?.toString() ?? '';
      if (loan.hasAgreedTotal) _total.text = amountInput(loan.total);
      if (loan.emiStartDate != null) _emiStart = loan.emiStartDate!;
      _showMore = loan.notes.isNotEmpty || loan.hasAgreedTotal;
    }
    _openedMath = _math();
    _opened = _snapshot();
  }

  @override
  void dispose() {
    for (final c in [_principal, _name, _rate, _months, _emi, _day, _total, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  /// What the total is worked out from.
  String _math() =>
      [_principal.text, _rate.text, _isEmi, _months.text, _emi.text, _emiStart, _day.text, _total.text].join('|');
  String _snapshot() => [_math(), _type, _name.text, _notes.text, _startDate, _repaymentDate].join('|');

  int get _tenure => int.tryParse(_months.text.trim()) ?? 0;
  double? get _ratePct => _rate.text.trim().isEmpty ? 0 : parseRate(_rate.text);
  int? get _emiDay => int.tryParse(_day.text.trim());

  /// The typed EMI, null when it is left to be calculated.
  double? get _ownEmi {
    final v = parseAmount(_emi.text) ?? 0;
    return v > 0 ? v : null;
  }

  bool get _neverEnds {
    final own = _ownEmi;
    final rate = _ratePct ?? 0;
    return own != null && rate > 0 && own <= (parseAmount(_principal.text) ?? 0) * rate / 1200;
  }

  /// Empty until amount, months and rate make sense.
  List<EmiScheduleRow> get _schedule => _ratePct == null || _tenure > 600
      ? const []
      : buildSchedule(
          principal: parseAmount(_principal.text) ?? 0,
          annualRatePercent: _ratePct!,
          tenureMonths: _tenure,
          startDate: _emiStart,
          dayOfMonth: _emiDay,
          emiOverride: _ownEmi,
        );

  Future<void> _pick(DateTime initial, ValueChanged<DateTime> onPicked) async {
    final picked = await pickDay(context, initial: initial, last: DateTime(2100));
    if (picked != null && mounted) setState(() => onPicked(picked));
  }

  Future<void> _save() async {
    if (saving) return;
    final principal = parseAmount(_principal.text) ?? 0;
    final agreed = _total.text.trim().isEmpty ? null : parseAmount(_total.text) ?? 0;
    final day = _day.text.trim();
    final found = {
      if (principal <= 0) 'principal': 'Enter an amount, such as 50,000',
      if (_name.text.trim().isEmpty) 'name': 'Enter a name',
      if (_ratePct == null) 'rate': 'Enter a rate, such as 8.5',
      if (_isEmi) ...{
        if (_tenure <= 0 || _tenure > 600) 'months': 'Enter 1 to 600 months',
        if (_emi.text.trim().isNotEmpty && parseAmount(_emi.text) == null)
          'emi': 'Enter an amount, or leave it empty'
        else if (_neverEnds)
          'emi': 'This EMI does not cover the interest. The loan would never end.',
        if (day.isNotEmpty && (_emiDay == null || _emiDay! < 1 || _emiDay! > 31)) 'day': 'Enter a day from 1 to 31',
      } else if (agreed != null && agreed <= principal)
        'total': 'Enter more than the amount of the loan, or leave it empty',
    };
    if (found.containsKey('day') || found.containsKey('total')) _showMore = true;
    if (!check(found)) return;

    // As it is now: a repayment may have arrived while the form was open.
    final old = widget.loan == null
        ? null
        : (ref.read(loansStreamProvider).valueOrNull ?? const <Loan>[]).where((l) => l.id == widget.loan!.id).firstOrNull ??
            widget.loan;
    // Renaming must not recalculate a total that was set elsewhere.
    final total = old != null && _math() == _openedMath
        ? old.total
        : _isEmi
            ? scheduleTotal(_schedule)
            : agreed ?? principal;
    final loan = old != null
        ? old.copyWith(
            type: _type,
            name: _name.text.trim(),
            principal: principal,
            total: total,
            interestRate: _ratePct,
            repaymentDate: () => _repaymentDate,
            createdAt: _startDate,
            notes: _notes.text.trim(),
            isEmi: _isEmi,
            // With EMIs switched off their figures stay, in case they are
            // switched on again.
            emiAmount: _isEmi ? () => _ownEmi : null,
            tenureMonths: _isEmi ? _tenure : null,
            emiStartDate: _isEmi ? _emiStart : null,
            emiDayOfMonth: _isEmi ? _emiDay ?? (old.emiDayOfMonth == null ? null : _emiStart.day) : null,
          )
        : Loan(
            id: _id,
            type: _type,
            name: _name.text.trim(),
            principal: principal,
            total: total,
            interestRate: _ratePct!,
            repaymentDate: _repaymentDate,
            notes: _notes.text.trim(),
            createdAt: _startDate,
            isEmi: _isEmi,
            emiAmount: _isEmi ? _ownEmi : null,
            tenureMonths: _isEmi ? _tenure : null,
            emiStartDate: _isEmi ? _emiStart : null,
            emiDayOfMonth: _isEmi ? _emiDay ?? _emiStart.day : null,
          );
    final notifier = ref.read(loanNotifierProvider.notifier);
    if (await store(() => old != null ? notifier.updateLoan(loan) : notifier.addLoan(loan)) && mounted) {
      showAppToast(context, old != null ? 'Loan updated' : 'Loan added');
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => AppSheet(
        title: widget.loan != null ? 'Edit loan' : 'Add loan',
        busy: saving,
        isDirty: () => _snapshot() != _opened,
        footer: footer(onSave: _save, label: widget.loan != null ? 'Save changes' : 'Save'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSegmented(
              options: const [('taken', 'I owe'), ('given', 'Owed to me')],
              selected: _type,
              onChanged: (v) => setState(() => _type = v),
            ),
            at(
              'principal',
              AmountField(
                controller: _principal,
                focusNode: focusOf('principal'),
                autofocus: widget.loan == null,
                error: errors['principal'],
                onChanged: changed('principal'),
              ),
            ),
            fieldGap,
            at(
              'name',
              AppTextField(
                label: 'Person or lender',
                controller: _name,
                focusNode: focusOf('name'),
                hint: 'Such as HDFC Bank',
                capitalization: TextCapitalization.words,
                error: errors['name'],
                onChanged: changed('name'),
              ),
            ),
            const SizedBox(height: 6),
            SwitchRow(
              title: 'Repaid in monthly EMIs',
              value: _isEmi,
              onChanged: (v) => setState(() => _isEmi = v),
            ),
            const SizedBox(height: 6),
            if (_isEmi) ..._emiFields() else ..._plainFields(),
            const SizedBox(height: 4),
            MoreDetails(open: _showMore, onTap: () => setState(() => _showMore = !_showMore)),
            if (_showMore) ..._more(),
          ],
        ),
      );

  Widget _rateField() => at(
        'rate',
        AppTextField(
          label: 'Interest rate',
          controller: _rate,
          focusNode: focusOf('rate'),
          hint: '0',
          suffix: '% a year',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          error: errors['rate'],
          onChanged: changed('rate'),
        ),
      );

  List<Widget> _plainFields() => [
        FieldPair(
          _rateField(),
          SelectField.date(
            label: 'Repayment date',
            optional: true,
            value: _repaymentDate == null ? null : shortDate(_repaymentDate!),
            onTap: () => _pick(_repaymentDate ?? appNow().add(const Duration(days: 30)), (d) => _repaymentDate = d),
            onClear: () => setState(() => _repaymentDate = null),
          ),
        ),
      ];

  List<Widget> _emiFields() {
    final hidden = ref.watch(hideAmountsProvider);
    final schedule = _schedule;
    final principal = parseAmount(_principal.text) ?? 0;
    final calculated = _ratePct == null || _tenure > 600 ? 0.0 : computeEmi(principal, _ratePct!, _tenure);
    return [
      FieldPair(
        _rateField(),
        at(
          'months',
          AppTextField(
            label: 'Months',
            controller: _months,
            focusNode: focusOf('months'),
            hint: 'Such as 60',
            keyboardType: TextInputType.number,
            formatters: [FilteringTextInputFormatter.digitsOnly],
            error: errors['months'],
            onChanged: changed('months'),
          ),
        ),
      ),
      fieldGap,
      FieldPair(
        SelectField.date(
          label: 'First EMI',
          value: shortDate(fromIst(_emiStart.year, _emiStart.month, _emiStart.day)),
          onTap: () => _pick(fromIst(_emiStart.year, _emiStart.month, _emiStart.day), (d) {
            final day = ist(d);
            // The other EMIs follow the first one, unless they had a day of
            // their own.
            if (_emiDay == _emiStart.day) _day.text = '${day.day}';
            _emiStart = DateTime(day.year, day.month, day.day);
          }),
        ),
        at(
          'emi',
          AppTextField.amount(
            label: 'EMI',
            controller: _emi,
            focusNode: focusOf('emi'),
            optional: true,
            hint: calculated > 0 && !hidden ? amountInput(calculated) : '',
            helper: _ownEmi == null ? 'Calculated. Type your own if your bank says otherwise.' : null,
            error: errors['emi'],
            onChanged: changed('emi'),
          ),
        ),
      ),
      if (schedule.isNotEmpty && !_neverEnds) ...[
        const SizedBox(height: 14),
        _summary(schedule, principal),
      ],
    ];
  }

  Widget _summary(List<EmiScheduleRow> schedule, double principal) {
    final money = ref.watch(moneyProvider);
    final total = scheduleTotal(schedule);
    return DecoratedBox(
      decoration: BoxDecoration(color: AppColors.inputFill, borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: FactLines(
          children: [
            FactLine('You will ${_type == 'taken' ? 'repay' : 'receive'}', money(total)),
            FactLine('Of which interest', money(total - principal)),
            FactLine('Last EMI', shortDate(Loan.dueInstant(schedule.last))),
          ],
        ),
      ),
    );
  }

  List<Widget> _more() => [
        SelectField.date(
          label: 'Start date',
          value: shortDate(_startDate),
          onTap: () => _pick(_startDate, (d) => _startDate = d),
        ),
        fieldGap,
        if (_isEmi) ...[
          at(
            'day',
            AppTextField(
              label: 'EMI day of the month',
              controller: _day,
              focusNode: focusOf('day'),
              optional: true,
              hint: '${_emiStart.day}',
              helper: 'The same day as the first EMI if left empty.',
              keyboardType: TextInputType.number,
              formatters: [FilteringTextInputFormatter.digitsOnly],
              error: errors['day'],
              onChanged: changed('day'),
            ),
          ),
          fieldGap,
        ] else if (widget.loan?.hasAgreedTotal ?? false) ...[
          // Set on the web. Shown so that it can be corrected here too.
          at(
            'total',
            AppTextField.amount(
              label: 'Total with interest',
              controller: _total,
              focusNode: focusOf('total'),
              optional: true,
              helper: 'Used instead of the rate. Leave it empty to go by the rate.',
              error: errors['total'],
              onChanged: changed('total'),
            ),
          ),
          fieldGap,
        ],
        AppTextField(
          label: 'Note',
          controller: _notes,
          optional: true,
          maxLines: 3,
          capitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}),
        ),
      ];
}
