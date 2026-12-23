import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_spacing.dart';
import '../domain/emi.dart';
import '../models/loan_model.dart';
import '../services/loan_providers.dart';

class AddLoanSheet extends ConsumerStatefulWidget {
  final Loan? loan;
  const AddLoanSheet({super.key, this.loan});

  @override
  ConsumerState<AddLoanSheet> createState() => _AddLoanSheetState();
}

class _AddLoanSheetState extends ConsumerState<AddLoanSheet> {
  final _nameController = TextEditingController();
  final _principalController = TextEditingController();
  final _interestRateController = TextEditingController();
  final _notesController = TextEditingController();
  final _tenureController = TextEditingController();
  final _emiController = TextEditingController();

  String _type = 'given'; // given | taken
  DateTime _startDate = DateTime.now();
  DateTime? _repaymentDate;
  bool _isSaving = false;
  bool _isEmi = false;
  DateTime _emiStartDate = emiDueDate(DateTime.now(), 1);

  @override
  void initState() {
    super.initState();
    final loan = widget.loan;
    if (loan != null) {
      _nameController.text = loan.name;
      _principalController.text = loan.principal == loan.principal.toInt()
          ? loan.principal.toInt().toString()
          : loan.principal.toString();
      _interestRateController.text = loan.interestRate == loan.interestRate.toInt()
          ? loan.interestRate.toInt().toString()
          : loan.interestRate.toString();
      _notesController.text = loan.notes;
      _type = loan.type;
      _startDate = loan.createdAt;
      _repaymentDate = loan.repaymentDate;
      _isEmi = loan.isEmi;
      if (loan.tenureMonths != null) {
        _tenureController.text = loan.tenureMonths.toString();
      }
      if (loan.emiAmount != null) {
        _emiController.text = _plain(loan.emiAmount!);
      }
      if (loan.emiStartDate != null) _emiStartDate = loan.emiStartDate!;
    }
    // Refresh the computed EMI preview as the inputs change.
    for (final c in [
      _principalController,
      _interestRateController,
      _tenureController,
      _emiController,
    ]) {
      c.addListener(_onInputChanged);
    }
  }

  void _onInputChanged() {
    if (mounted && _isEmi) setState(() {});
  }

  static String _plain(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  double get _principalInput =>
      double.tryParse(_principalController.text.trim()) ?? 0;
  double get _rateInput =>
      double.tryParse(_interestRateController.text.trim()) ?? 0;
  int get _tenureInput => int.tryParse(_tenureController.text.trim()) ?? 0;
  double? get _emiOverrideInput {
    final v = double.tryParse(_emiController.text.trim());
    return (v != null && v > 0) ? v : null;
  }

  double get _computedEmi =>
      computeEmi(_principalInput, _rateInput, _tenureInput);

  Future<void> _pickEmiStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _emiStartDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.accent,
            onPrimary: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _emiStartDate = picked);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _principalController.dispose();
    _interestRateController.dispose();
    _notesController.dispose();
    _tenureController.dispose();
    _emiController.dispose();
    super.dispose();
  }

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.primaryNavy,
            onPrimary: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _startDate = picked);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _repaymentDate ?? DateTime.now().add(const Duration(days: 30)),
      firstDate: DateTime(2000),
      lastDate: DateTime(2030),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.accent,
            onPrimary: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _repaymentDate = picked);
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final principalText = _principalController.text.trim();
    if (name.isEmpty || principalText.isEmpty) return;

    final principal = double.tryParse(principalText) ?? 0;
    final interestRate = double.tryParse(_interestRateController.text.trim()) ?? 0.0;

    // Calculate total based on interest rate accrued up to today
    final days = DateTime.now().difference(_startDate).inDays;
    final elapsedDays = days > 0 ? days : 0;
    final interest = principal * (interestRate / 100.0) * (elapsedDays / 365.0);
    var calculatedTotal = principal + interest;

    if (_isEmi && _tenureInput <= 0) return; // an EMI loan needs a tenure
    final isEmi = _isEmi;
    final emiOverride = isEmi ? _emiOverrideInput : null;
    if (isEmi) {
      calculatedTotal = scheduleTotal(buildSchedule(
        principal: principal,
        annualRatePercent: interestRate,
        tenureMonths: _tenureInput,
        startDate: _emiStartDate,
        emiOverride: emiOverride,
      ));
    }

    Navigator.pop(context);

    final oldLoan = widget.loan;
    if (oldLoan != null) {
      // EDIT MODE
      final updatedLoan = oldLoan.copyWith(
        type: _type,
        name: name,
        principal: principal,
        total: oldLoan.status == 'paid' ? oldLoan.total : calculatedTotal,
        interestRate: interestRate,
        repaymentDate: _repaymentDate,
        createdAt: _startDate,
        notes: _notesController.text.trim(),
        isEmi: isEmi,
        emiAmount: () => emiOverride,
        tenureMonths: isEmi ? _tenureInput : null,
        emiStartDate: isEmi ? _emiStartDate : null,
        emiDayOfMonth: isEmi ? _emiStartDate.day : null,
      );
      ref.read(loanNotifierProvider.notifier).updateLoan(updatedLoan);
    } else {
      // ADD MODE
      final loan = Loan(
        id: const Uuid().v4(),
        type: _type,
        name: name,
        principal: principal,
        total: calculatedTotal,
        interestRate: interestRate,
        repaymentDate: _repaymentDate,
        status: 'active',
        notes: _notesController.text.trim(),
        createdAt: _startDate,
        isEmi: isEmi,
        emiAmount: emiOverride,
        tenureMonths: isEmi ? _tenureInput : null,
        emiStartDate: isEmi ? _emiStartDate : null,
        emiDayOfMonth: isEmi ? _emiStartDate.day : null,
      );
      ref.read(loanNotifierProvider.notifier).addLoan(loan);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screenPadding,
        AppSpacing.md,
        AppSpacing.screenPadding,
        bottom + AppSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderLight,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(widget.loan != null ? 'Edit Loan' : 'Add Loan', style: AppTextStyles.h2),
            const SizedBox(height: AppSpacing.md),

            // Type toggle
            Row(
              children: [
                Expanded(
                  child: _TypeToggle(
                    label: 'They owe me',
                    icon: Icons.call_received_rounded,
                    isSelected: _type == 'given',
                    color: AppColors.incomeGreen,
                    onTap: () => setState(() => _type = 'given'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _TypeToggle(
                    label: 'I owe them',
                    icon: Icons.call_made_rounded,
                    isSelected: _type == 'taken',
                    color: AppColors.expenseRed,
                    onTap: () => setState(() => _type = 'taken'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            _Field(controller: _nameController, label: 'Name', hint: 'e.g. Narasimha'),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: _Field(
                    controller: _principalController,
                    label: 'Principal ₹',
                    hint: '0',
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _Field(
                    controller: _interestRateController,
                    label: 'Interest Rate %',
                    hint: '0.0',
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            _Field(controller: _notesController, label: 'Notes', hint: 'Optional'),
            const SizedBox(height: AppSpacing.sm),

            // Start Date picker
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Start Date', style: AppTextStyles.label),
                const SizedBox(height: AppSpacing.xs),
                GestureDetector(
                  onTap: _pickStartDate,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md, vertical: 14),
                    decoration: BoxDecoration(
                      color: AppColors.inputFill,
                      borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.calendar_today_rounded,
                            size: 16, color: AppColors.primaryNavy),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Started: ${DateFormat('d MMM yyyy').format(_startDate)}',
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: AppColors.primaryNavy,
                            ),
                          ),
                        ),
                        const Icon(Icons.arrow_drop_down_rounded, color: AppColors.primaryNavy),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),

            // Repayment date
            GestureDetector(
              onTap: _pickDate,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md, vertical: 14),
                decoration: BoxDecoration(
                  color: AppColors.inputFill,
                  borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_rounded,
                        size: 16, color: AppColors.mutedText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _repaymentDate == null
                            ? 'Set repayment date (optional)'
                            : 'Due: ${DateFormat('d MMM yyyy').format(_repaymentDate!)}',
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: _repaymentDate == null
                              ? AppColors.mutedText
                              : AppColors.primaryNavy,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),

            // EMI toggle
            Container(
              padding: const EdgeInsets.only(left: AppSpacing.md),
              decoration: BoxDecoration(
                color: AppColors.inputFill,
                borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event_repeat_rounded,
                      size: 16, color: AppColors.primaryNavy),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Repaid in monthly EMIs',
                      style: AppTextStyles.bodyMedium
                          .copyWith(color: AppColors.primaryNavy),
                    ),
                  ),
                  Switch(
                    value: _isEmi,
                    activeTrackColor: AppColors.accent,
                    onChanged: (v) => setState(() => _isEmi = v),
                  ),
                ],
              ),
            ),
            if (_isEmi) ...[
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: _Field(
                      controller: _tenureController,
                      label: 'Tenure (months)',
                      hint: 'e.g. 24',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: _Field(
                      controller: _emiController,
                      label: 'EMI ₹ (optional)',
                      hint: _computedEmi > 0 ? _plain(_computedEmi) : 'Auto',
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _computedEmi > 0
                    ? 'Calculated EMI: ₹${NumberFormat('#,##,##0.00').format(_computedEmi)}'
                        '${_emiOverrideInput != null ? ' · using your EMI' : ''}'
                    : 'Enter principal, rate and tenure to calculate the EMI',
                style: AppTextStyles.caption,
              ),
              const SizedBox(height: AppSpacing.sm),
              GestureDetector(
                onTap: _pickEmiStartDate,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md, vertical: 14),
                  decoration: BoxDecoration(
                    color: AppColors.inputFill,
                    borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
                    border: Border.all(color: AppColors.borderLight),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.calendar_month_rounded,
                          size: 16, color: AppColors.primaryNavy),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'First EMI: ${DateFormat('d MMM yyyy').format(_emiStartDate)}',
                          style: AppTextStyles.bodyMedium
                              .copyWith(color: AppColors.primaryNavy),
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down_rounded,
                          color: AppColors.primaryNavy),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),

            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton(
                onPressed: _isSaving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryNavy,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                  ),
                ),
                child: _isSaving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : Text(widget.loan != null ? 'Save Changes' : 'Save Loan', style: AppTextStyles.buttonText),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TypeToggle extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isSelected;
  final Color color;
  final VoidCallback onTap;

  const _TypeToggle({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: isSelected ? color.withValues(alpha: 0.1) : AppColors.inputFill,
          borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
          border: Border.all(
              color: isSelected ? color : AppColors.borderLight),
        ),
        child: Column(
          children: [
            Icon(icon, size: 20, color: AppColors.primaryNavy),
            const SizedBox(height: 4),
            Text(
              label,
              style: AppTextStyles.label.copyWith(
                color: isSelected ? color : AppColors.mutedText,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final TextInputType keyboardType;

  const _Field({
    required this.controller,
    required this.label,
    required this.hint,
    this.keyboardType = TextInputType.text,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTextStyles.label),
        const SizedBox(height: AppSpacing.xs),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          style: AppTextStyles.bodyMedium,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppTextStyles.caption,
            filled: true,
            fillColor: AppColors.inputFill,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
              borderSide: const BorderSide(color: AppColors.borderLight),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
              borderSide: const BorderSide(color: AppColors.borderLight),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
              borderSide:
                  const BorderSide(color: AppColors.accent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
