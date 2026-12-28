import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/sheet_form.dart';
import '../../accounts/presentation/widgets/account_picker.dart';
import '../../accounts/services/account_providers.dart';
import '../../expenses/models/expense_model.dart';
import '../../expenses/services/expense_providers.dart';
import '../models/loan_model.dart';
import '../services/loan_providers.dart';

/// Category for a repayment recorded as a transaction: an EMI paid out for a
/// loan you took, money received back for one you gave.
({String categoryId, String subcategoryId}) repaymentCategory(String loanType) =>
    loanType == 'taken'
        ? (categoryId: 'finance', subcategoryId: 'finance.loan_emi')
        : (categoryId: 'income', subcategoryId: 'income.received');

/// Adds [repayment] to [loan]'s log; the loan becomes paid once nothing is
/// outstanding.
Loan applyRepayment(Loan loan, LoanRepayment repayment) {
  final updated = loan.copyWith(repayments: [...loan.repayments, repayment]);
  return updated.outstanding <= 0 ? updated.copyWith(status: 'paid') : updated;
}

class RecordRepaymentSheet extends ConsumerStatefulWidget {
  final Loan loan;
  const RecordRepaymentSheet({super.key, required this.loan});

  @override
  ConsumerState<RecordRepaymentSheet> createState() => _RecordRepaymentSheetState();
}

class _RecordRepaymentSheetState extends ConsumerState<RecordRepaymentSheet> with SheetForm {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _today = appNow();
  late DateTime _date = _today;
  bool _addTransaction = true;
  bool _showMore = false;
  String? _accountId;

  /// Fixed for this form, so trying again never records anything twice.
  final _repaymentId = const Uuid().v4();
  final _expenseId = const Uuid().v4();

  /// The repayment is in, only the transaction is still to be added.
  bool _recorded = false;
  late final String _opened;

  Loan get _loan =>
      (ref.read(loansStreamProvider).valueOrNull ?? const <Loan>[]).where((l) => l.id == widget.loan.id).firstOrNull ??
      widget.loan;

  @override
  void initState() {
    super.initState();
    final suggested = widget.loan.suggestedRepayment;
    if (suggested > 0) _amount.text = amountInput(suggested);
    _opened = _amount.text;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await pickDay(context, initial: _date, last: DateTime(2100));
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<bool> _record(double amount) async {
    final loan = _loan;
    final day = ist(_date);
    _recorded = loan.repayments.any((r) => r.id == _repaymentId) ||
        await ref.read(loanNotifierProvider.notifier).updateLoan(applyRepayment(
              loan,
              LoanRepayment(
                id: _repaymentId,
                date: DateTime(day.year, day.month, day.day),
                amount: amount,
                note: _note.text.trim(),
              ),
            ));
    return _recorded;
  }

  Future<bool> _addToTransactions(double amount) {
    final loan = widget.loan;
    final note = _note.text.trim();
    final isTaken = loan.type == 'taken';
    final cat = repaymentCategory(loan.type);
    return ref.read(expenseNotifierProvider.notifier).addExpense(Expense(
          id: _expenseId,
          // Positive = money out (EMI paid), negative = money in.
          amount: isTaken ? amount : -amount,
          category: '',
          categoryId: cat.categoryId,
          subcategoryId: cat.subcategoryId,
          note: note.isNotEmpty ? note : '${isTaken ? 'Repayment to' : 'Repayment from'} ${loan.name}',
          date: _date,
          merchant: loan.name,
          accountId: _accountId ?? ref.read(lastUsedAccountProvider) ?? 'default_bank',
          createdAt: DateTime.now(),
        ));
  }

  Future<void> _save() async {
    if (saving) return;
    final amount = parseAmount(_amount.text) ?? 0;
    if (!check({if (amount <= 0) 'amount': 'Enter an amount, such as 5,000'})) return;
    if (!_recorded && !await store(() => _record(amount))) return;
    if (_addTransaction &&
        !await store(
          () => _addToTransactions(amount),
          message: "The repayment is saved, but it couldn't be added to your transactions.",
        )) {
      return;
    }
    if (!mounted) return;
    showAppToast(context, '${ref.read(moneyProvider)(amount)} ${widget.loan.type == 'taken' ? 'repayment recorded' : 'received, recorded'}');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(loansStreamProvider);
    // Once recorded, the loan already includes this repayment.
    final loan = _recorded ? widget.loan : _loan;
    final money = ref.watch(moneyProvider);
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
    final isTaken = loan.type == 'taken';
    final late = loan.lateEmis;
    final next = loan.nextEmi;
    final typed = parseAmount(_amount.text) ?? 0;
    final after = ((loan.outstanding - typed) * 100).round() / 100;

    return AppSheet(
      title: isTaken ? 'Record repayment' : 'Record money received',
      busy: saving,
      isDirty: () => !_recorded && (_amount.text != _opened || _note.text.isNotEmpty || _date != _today),
      footer: footer(onSave: _save),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PrivateText('${loan.name}, ${money(loan.outstanding)} left', style: AppTextStyles.label),
          IgnorePointer(
            // What was recorded can no longer be changed here.
            ignoring: _recorded,
            child: at(
              'amount',
              AmountField(
                controller: _amount,
                focusNode: focusOf('amount'),
                error: errors['amount'],
                onChanged: changed('amount'),
              ),
            ),
          ),
          if (late.length > 1 && !_recorded) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                _suggestion('Next EMI', loan.dueUpTo(next!)),
                _suggestion('All ${late.length} due', loan.dueUpTo(late.last)),
              ],
            ),
          ],
          fieldGap,
          IgnorePointer(
            ignoring: _recorded,
            child: SelectField.date(
              label: isTaken ? 'Paid on' : 'Received on',
              value: _dayName(_date),
              onTap: _pickDate,
            ),
          ),
          const SizedBox(height: 6),
          SwitchRow(
            title: 'Also add it to transactions',
            caption: isTaken ? 'Shows as Loan EMI in your spending' : 'Shows as money received from people',
            value: _addTransaction,
            onChanged: (v) => setState(() {
              _addTransaction = v;
              if (!v && _recorded) failure = null;
            }),
          ),
          if (_addTransaction && accounts.isNotEmpty) ...[
            const SizedBox(height: 6),
            AccountField(
              label: isTaken ? 'Paid from' : 'Received in',
              accounts: accounts,
              selectedId: _accountId ?? ref.watch(lastUsedAccountProvider),
              onChanged: (id) => setState(() => _accountId = id),
            ),
          ],
          const SizedBox(height: 4),
          MoreDetails(open: _showMore, onTap: () => setState(() => _showMore = !_showMore)),
          if (_showMore) ...[
            AppTextField(label: 'Note', controller: _note, optional: true, capitalization: TextCapitalization.sentences),
            fieldGap,
          ],
          if (typed > 0 && !_recorded)
            Semantics(
              liveRegion: true,
              child: PrivateText(
                after < 0
                    ? 'This is ${money(-after)} more than what is left. The loan will be marked paid.'
                    : after == 0
                        ? 'After this, nothing is left. The loan will be marked paid.'
                        : 'After this, ${money(after)} is left.',
                style: AppTextStyles.label.copyWith(color: after < 0 ? AppColors.warningText : null),
              ),
            ),
        ],
      ),
    );
  }

  static String _dayName(DateTime d) => daysUntil(d) == 0 ? 'Today' : shortDate(d);

  Widget _suggestion(String label, double amount) {
    final selected = parseAmount(_amount.text) == amount;
    return AppChip(
      label: label,
      icon: selected ? Icons.check_outlined : null,
      selected: selected,
      onCard: true,
      onTap: () {
        _amount.text = amountInput(amount);
        changed('amount')(null);
      },
    );
  }
}
