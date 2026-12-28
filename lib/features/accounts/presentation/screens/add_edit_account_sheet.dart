import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/utils/money.dart';
import '../../../../core/widgets/app_controls.dart';
import '../../../../core/widgets/app_dialogs.dart';
import '../../../../core/widgets/app_fields.dart';
import '../../../../core/widgets/app_row.dart';
import '../../../../core/widgets/app_sheet.dart';
import '../../../../core/widgets/color_swatches.dart';
import '../../../../core/widgets/sheet_form.dart';
import '../../../../core/constants/app_text_styles.dart';
import '../../models/account_model.dart';
import '../../services/account_providers.dart';
import '../widgets/removed_accounts_sheet.dart';
import '../widgets/adjust_balance_sheet.dart';

const _colors = {
  0xFF1E3A8A: 'Navy',
  0xFF0284C7: 'Blue',
  0xFF16A34A: 'Green',
  0xFF991B1B: 'Crimson',
  0xFFD97706: 'Amber',
  0xFF7C3AED: 'Violet',
  0xFFDB2777: 'Pink',
  0xFF4B5563: 'Slate',
};

class AddEditAccountSheet extends ConsumerStatefulWidget {
  final Account? account;
  const AddEditAccountSheet({super.key, this.account});

  @override
  ConsumerState<AddEditAccountSheet> createState() => _AddEditAccountSheetState();
}

class _AddEditAccountSheetState extends ConsumerState<AddEditAccountSheet> with SheetForm {
  final _name = TextEditingController();
  final _institution = TextEditingController();
  final _balance = TextEditingController();
  final _limit = TextEditingController();
  final _dueDay = TextEditingController();

  AccountType _type = AccountType.bank_account;

  /// Null until one is chosen: a new account starts with an unused colour.
  int? _chosenColor;
  int get _color {
    if (_chosenColor != null) return _chosenColor!;
    final used = {
      for (final a in ref.read(accountsStreamProvider).valueOrNull ?? const <Account>[]) a.colorValue,
    };
    return _colors.keys.firstWhere((c) => !used.contains(c), orElse: () => _colors.keys.first);
  }


  /// Who the account belongs to: personal, business, or mixed (asks per capture).
  String _ownership = 'personal';
  bool _showMore = false;

  /// Fixed for this form, so trying again never adds a second account.
  final _id = const Uuid().v4();
  late final String _opened;
  bool _inCredit = false;
  late final double? _openedBalance;

  /// The balance as it is stored: below zero for a card in credit.
  double? get _typedBalance {
    final v = parseSignedAmount(_balance.text);
    return v != null && _inCredit ? -v : v;
  }

  bool get _isCard => _type == AccountType.credit_card;

  @override
  void initState() {
    super.initState();
    final a = widget.account;
    if (a != null) {
      _name.text = a.name;
      _institution.text = a.institution;
      _balance.text = openingText(a);
      _inCredit = a.isInCredit;
      _limit.text = a.creditLimit > 0 ? amountInput(a.creditLimit) : '';
      _dueDay.text = a.dueDay?.toString() ?? '';
      _type = a.type;
      _chosenColor = a.colorValue;
      _ownership = a.ownership;
      _showMore = a.institution.isNotEmpty || a.ownership != 'personal';
    }
    _openedBalance = _typedBalance;
    _opened = _snapshot();
  }

  @override
  void dispose() {
    for (final c in [_name, _institution, _balance, _limit, _dueDay]) {
      c.dispose();
    }
    super.dispose();
  }

  String _snapshot() =>
      [_name.text, _institution.text, _balance.text, _limit.text, _dueDay.text, _type, _chosenColor, _ownership, _inCredit].join('|');

  Future<void> _pickType() async {
    final picked = await pickOption<AccountType>(
      context,
      title: 'Type',
      selected: _type,
      options: [
        for (final t in AccountType.values) PickOption(t, t.displayName, leading: IconBox(icon: t.icon)),
      ],
    );
    if (picked == null || !mounted || picked.value == _type) return;
    setState(() {
      _type = picked.value;
      // Only a card can be in credit; elsewhere the same money has a minus.
      if (_inCredit && !_isCard) {
        final v = _typedBalance;
        _inCredit = false;
        if (v != null && v < 0) _balance.text = '-${amountInput(-v)}';
      }
    });
  }

  /// Opens over this form, so nothing typed here is lost by looking.
  Future<void> _restore() async {
    final restored = await showAppSheet<bool>(context, (_) => const RemovedAccountsSheet());
    if (restored == true && mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (saving) return;
    final balance = _typedBalance;
    final limit = _limit.text.trim().isEmpty ? 0.0 : parseAmount(_limit.text);
    final dueDay = int.tryParse(_dueDay.text.trim());
    if (!check({
      if (_name.text.trim().isEmpty) 'name': 'Enter a name',
      if (_balance.text.trim().isNotEmpty && balance == null) 'balance': 'Enter an amount, such as 24,500',
      if (_isCard && limit == null) 'limit': 'Enter an amount, such as 1,00,000',
      if (_isCard && _dueDay.text.trim().isNotEmpty && (dueDay == null || dueDay < 1 || dueDay > 31))
        'dueDay': 'Enter a day from 1 to 31',
    })) {
      return;
    }

    final old = widget.account;
    if (!await store(() => old != null ? _update(old, balance, limit!, dueDay) : _add(balance, limit!, dueDay))) {
      final removed = old != null && await ref.read(accountRepositoryProvider).isRemoved(old.id);
      if (removed && mounted) setState(() => failure = accountRemovedMessage);
      return;
    }
    if (!mounted) return;
    showAppToast(context, old != null ? 'Account updated' : 'Account added');
    Navigator.pop(context);
  }

  Future<bool> _update(Account old, double? balance, double limit, int? dueDay) async {
    final notifier = ref.read(accountNotifierProvider.notifier);
    return notifier.updateAccount(
      old.copyWith(
        name: _name.text.trim(),
        type: _type,
        institution: _institution.text.trim(),
        creditLimit: _isCard ? limit : 0.0,
        dueDay: () => _isCard ? dueDay : null,
        colorValue: _color,
        ownership: _ownership,
      ),
      // Only an edited balance field moves the balance. Comparing with what the
      // form opened with (not the live balance) means an SMS imported while the
      // sheet was open isn't undone by saving a rename.
      balance: balance == _openedBalance ? null : balance,
    );
  }

  Future<bool> _add(double? balance, double limit, int? dueDay) =>
      ref.read(accountNotifierProvider.notifier).addAccount(Account(
            id: _id,
            name: _name.text.trim(),
            type: _type,
            institution: _institution.text.trim(),
            currentBalance: balance ?? 0,
            creditLimit: _isCard ? limit : 0.0,
            dueDay: _isCard ? dueDay : null,
            colorValue: _color,
            ownership: _ownership,
            createdAt: DateTime.now(),
          ));

  @override
  Widget build(BuildContext context) {
    ref.watch(accountsStreamProvider);
    return AppSheet(
        title: widget.account != null ? 'Edit account' : 'Add account',
        busy: saving,
        isDirty: () => _snapshot() != _opened,
        footer: footer(onSave: _save, label: widget.account != null ? 'Save changes' : 'Save'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectField(label: 'Type', value: _type.displayName, onTap: _pickType),
            fieldGap,
            at(
              'name',
              AppTextField(
                label: 'Name',
                controller: _name,
                focusNode: focusOf('name'),
                hint: 'Such as HDFC Salary',
                capitalization: TextCapitalization.words,
                error: errors['name'],
                onChanged: changed('name'),
              ),
            ),
            fieldGap,
            at(
              'balance',
              AppTextField.amount(
                label: _inCredit
                    ? 'In credit'
                    : _isCard
                        ? 'Amount owed'
                        : 'Balance',
                controller: _balance,
                focusNode: focusOf('balance'),
                error: errors['balance'],
                onChanged: changed('balance'),
              ),
            ),
            if (_isCard && (widget.account?.isInCredit ?? false)) ...[
              const SizedBox(height: 6),
              InCreditSwitch(value: _inCredit, onChanged: (v) => setState(() => _inCredit = v)),
            ],
            if (_isCard) ...[
              fieldGap,
              FieldPair(
                at(
                  'limit',
                  AppTextField.amount(
                    label: 'Credit limit',
                    controller: _limit,
                    focusNode: focusOf('limit'),
                    optional: true,
                    error: errors['limit'],
                    onChanged: changed('limit'),
                  ),
                ),
                at(
                  'dueDay',
                  AppTextField(
                    label: 'Due day',
                    controller: _dueDay,
                    focusNode: focusOf('dueDay'),
                    optional: true,
                    hint: '1 to 31',
                    keyboardType: TextInputType.number,
                    formatters: [FilteringTextInputFormatter.digitsOnly],
                    error: errors['dueDay'],
                    onChanged: changed('dueDay'),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text('With a payment due day, the bill shows in Upcoming bills.', style: AppTextStyles.caption),
            ],
            const SizedBox(height: 4),
            MoreDetails(open: _showMore, onTap: () => setState(() => _showMore = !_showMore)),
            if (_showMore) ...[
              AppTextField(
                label: 'Bank or provider',
                controller: _institution,
                optional: true,
                hint: 'Such as HDFC Bank',
                capitalization: TextCapitalization.words,
              ),
              fieldGap,
              LabeledField(
                label: 'Used for',
                child: AppSegmented(
                  options: const [('personal', 'Personal'), ('business', 'Business'), ('mixed', 'Mixed')],
                  selected: _ownership,
                  onChanged: (v) => setState(() => _ownership = v),
                ),
              ),
              if (_ownership == 'mixed')
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Each captured transaction asks: personal or business?', style: AppTextStyles.caption),
                ),
              fieldGap,
              LabeledField(
                label: 'Colour',
                child: ColorSwatches(
                  colors: _colors.keys.toList(),
                  names: _colors.values.toList(),
                  selected: _color,
                  onChanged: (c) => setState(() => _chosenColor = c),
                ),
              ),
            ],
            if (widget.account == null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  // In line with More details above it.
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: _restore,
                  child: const Text('Restore a removed account')),
              ),
          ],
        ),
      );
  }
}
