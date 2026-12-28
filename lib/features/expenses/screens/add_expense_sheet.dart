import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/sheet_form.dart';
import '../../../core/widgets/transaction_tile.dart' show methodLabel;
import '../../accounts/models/account_model.dart';
import '../../accounts/presentation/screens/add_edit_account_sheet.dart';
import '../../accounts/presentation/widgets/account_picker.dart';
import '../../accounts/services/account_providers.dart';
import '../../categories/models/category.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/services/category_resolver.dart';
import '../../categories/services/merchant_categorizer.dart';
import '../../categories/services/recent_categories.dart';
import '../../categories/widgets/category_picker_sheet.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';
import '../services/category_move.dart';
import '../services/expense_providers.dart';
import '../widgets/delete_with_undo.dart';

Future<void> showAddExpenseSheet(BuildContext context, {Expense? expense, String? method}) => showAppSheet<void>(
      context,
      (_) => AddExpenseSheet(expense: expense, prefilledMethod: method),
    );

enum _Kind { expense, income, transfer }

/// One line of a split while it is being typed.
class _SplitDraft {
  CategorySelection? category;
  final TextEditingController amount;
  _SplitDraft({this.category, String amount = ''}) : amount = TextEditingController(text: amount);
}

class AddExpenseSheet extends ConsumerStatefulWidget {
  final Expense? expense;
  final double? prefilledAmount;
  final String? prefilledCategory;
  final String? prefilledNote;
  final String? prefilledMerchant;
  final String? prefilledMethod;
  final bool? prefilledIsCredit;

  const AddExpenseSheet({
    super.key,
    this.expense,
    this.prefilledAmount,
    this.prefilledCategory,
    this.prefilledNote,
    this.prefilledMerchant,
    this.prefilledMethod,
    this.prefilledIsCredit,
  });

  @override
  ConsumerState<AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends ConsumerState<AddExpenseSheet> with SheetForm {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _merchant = TextEditingController();

  CategorySelection? _selection;

  /// Picked by hand, so nothing replaces it. Otherwise [_selection] is only
  /// what the merchant suggests.
  bool _chosen = false;

  /// Where a suggestion comes from: the merchant's rule or a guess.
  bool _fromRule = false;
  final _merchantFocus = FocusNode();
  String? _accountId;
  String _method = 'upi';
  DateTime _date = appNow();

  /// A transfer moves money between two of your own accounts (e.g. paying the
  /// card bill from savings). It is neither spend nor income.
  _Kind _kind = _Kind.expense;
  String? _transferToId;
  bool _counted = true;

  /// Budgets count this cost over this many months (yearly premium -> 12).
  int _spreadMonths = 1;

  /// Personal or business; null until chosen, then the account's default applies.
  String? _scope;
  final List<_SplitDraft> _splits = [];
  bool _showMore = false;

  /// Fixed for this form, so trying again never adds it twice.
  final _id = const Uuid().v4();
  late final String _opened;

  bool get _isTransfer => _kind == _Kind.transfer;
  bool get _isCredit => _kind == _Kind.income;
  bool get _editing => widget.expense != null;

  static const _methods = ['upi', 'card', 'cash'];

  @override
  void initState() {
    super.initState();
    // Saving starts from the record as it is then, so keep it up to date.
    ref.listenManual(expensesStreamProvider, (_, _) {});
    final exp = widget.expense;
    if (exp != null) {
      _amount.text = amountInput(exp.amount.abs());
      _note.text = exp.note;
      _merchant.text = exp.merchant;
      _selection = CategorySelection(exp.categoryId, exp.subcategoryId);
      _chosen = true;
      _accountId = exp.accountId;
      _date = exp.date;
      _method = exp.method.toLowerCase();
      _kind = exp.transferAccountId.isNotEmpty
          ? _Kind.transfer
          : exp.amount < 0
              ? _Kind.income
              : _Kind.expense;
      _transferToId = _isTransfer ? exp.transferAccountId : null;
      _counted = _isTransfer || exp.isCountedAsSpend;
      _spreadMonths = exp.spreadMonths;
      _scope = exp.scope;
      for (final l in exp.splits) {
        _splits.add(_SplitDraft(category: CategorySelection(l.categoryId, l.subcategoryId), amount: amountInput(l.amount)));
      }
      _showMore = exp.note.isNotEmpty || !_counted || _spreadMonths > 1 || _splits.isNotEmpty;
    } else {
      if ((widget.prefilledAmount ?? 0) > 0) _amount.text = amountInput(widget.prefilledAmount!);
      _note.text = widget.prefilledNote ?? '';
      _merchant.text = widget.prefilledMerchant ?? '';
      if (widget.prefilledCategory != null) {
        _selection = CategoryResolver.fromLegacyName(widget.prefilledCategory!);
        _chosen = true;
      }
      final method = widget.prefilledMethod?.toLowerCase();
      if (method != null && _methods.contains(method)) {
        _method = method;
        if (method == 'cash') _accountId = _cashAccountId;
      }
      if (widget.prefilledIsCredit ?? false) _kind = _Kind.income;
      _showMore = _note.text.isNotEmpty;
    }
    _merchantFocus.addListener(_onMerchantFocus);
    _opened = _snapshot();
  }

  /// Everything the user can change, to tell whether anything was.
  String _snapshot() => [
        _amount.text, _note.text, _merchant.text, _selection?.categoryId, _selection?.subcategoryId, _accountId, _method,
        _date.millisecondsSinceEpoch, _kind, _transferToId, _counted, _spreadMonths, _scope,
        for (final s in _splits) '${s.category?.categoryId}/${s.category?.subcategoryId}/${s.amount.text}',
      ].join('\u0000');

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _merchant.dispose();
    _merchantFocus.dispose();
    for (final s in _splits) {
      s.amount.dispose();
    }
    super.dispose();
  }

  static const _cashAccountId = 'default_cash';

  List<Account> get _accounts => ref.read(accountsStreamProvider).valueOrNull ?? const [];

  /// The account the form shows as selected: by default the last one used.
  String get _currentAccountId => _accountId ?? ref.read(lastUsedAccountProvider) ?? 'default_bank';

  /// "Cash" saves to [_cashAccountId], which used to be referenced but never
  /// created, so cash spends changed no balance and showed under no account.
  /// Create it on first use.
  Future<void> _ensureCashAccount() async {
    final repo = ref.read(accountRepositoryProvider);
    if (await repo.getAccount(_cashAccountId) != null) return;
    await repo.addAccount(Account(
      id: _cashAccountId,
      name: 'Cash',
      type: AccountType.cash,
      currentBalance: 0,
      colorValue: 0xFF22C55E,
      createdAt: DateTime.now(),
    ));
  }

  /// What the split lines still leave of the amount, in rupees; null while the
  /// amount or a line cannot be read.
  double? get _splitLeft {
    final total = parseAmount(_amount.text);
    if (total == null) return null;
    var left = (total * 100).round();
    for (final s in _splits) {
      final v = s.amount.text.trim().isEmpty ? 0.0 : parseAmount(s.amount.text);
      if (v == null) return null;
      left -= (v * 100).round();
    }
    return left / 100;
  }

  bool get _usesSplit => _kind == _Kind.expense && _splits.isNotEmpty;

  String? _splitError() {
    if (!_usesSplit) return null;
    if (_splits.any((s) => s.category == null)) return 'Choose a category for each part of the split.';
    if (_splits.any((s) => (parseAmount(s.amount.text) ?? 0) <= 0)) return 'Enter an amount for each part of the split.';
    return _splitLeft == 0 ? null : 'The parts of the split must add up to the amount.';
  }

  /// What the merchant's rule, or else its name, says.
  Future<({CategorySelection to, bool rule})?> _suggest(String merchant) async {
    if (merchant.isEmpty) return null;
    final rule = await ref.read(expenseRepositoryProvider).getMerchantRule(merchant);
    final to = rule ?? MerchantCategorizer.categorize(merchant);
    return to == null || !_fits(to) ? null : (to: to, rule: rule != null);
  }

  /// An expense category makes no sense on income and vice versa.
  bool _fits(CategorySelection to) {
    final of = ref.read(categoryRegistryProvider).categoryOrFallback(to.categoryId).kind;
    return of == CategoryKind.transfer || (of == CategoryKind.income) == _isCredit;
  }

  void _onMerchantFocus() {
    if (!mounted) return;
    // Past merchants show only while typing.
    setState(() {});
    if (!_merchantFocus.hasFocus) _showSuggestion();
  }

  Future<void> _showSuggestion() async {
    if (_chosen || _isTransfer) return;
    final merchant = _merchant.text.trim();
    ({CategorySelection to, bool rule})? found;
    try {
      found = await _suggest(merchant);
    } catch (_) {
      return; // Only a suggestion: saving looks again.
    }
    if (!mounted || _chosen || _isTransfer || merchant != _merchant.text.trim()) return;
    setState(() {
      _selection = found?.to;
      _fromRule = found?.rule ?? false;
    });
  }

  Future<void> _save() async {
    if (saving) return;
    final accounts = _accounts;
    final accountId = _currentAccountId;
    final amount = parseAmount(_amount.text);
    final split = _splitError();
    final ok = check({
      if (_amount.text.trim().isEmpty)
        'amount': 'Enter an amount'
      else if (amount == null || amount <= 0)
        'amount': 'Enter an amount above 0, such as 1,250 or 99.50',
      if (_isTransfer && _transferToId == null)
        'to': 'Choose the account the money went to'
      else if (_isTransfer && _transferToId == accountId)
        'to': 'Choose a different account from the one above',
      if (split != null) 'split': split,
    });
    if (!ok) return;

    final merchant = _merchant.text.trim();
    final old = widget.expense;
    late CategorySelection selection;
    final saved = await store(() async {
      final notifier = ref.read(expenseNotifierProvider.notifier);
      if (accountId == _cashAccountId) await _ensureCashAccount();
      // No choice by hand: merchant rule, then keyword guess, then default.
      // One that was a transfer already keeps its kind, e.g. a card payment.
      final sameTransfer = _isTransfer && (old?.transferAccountId.isNotEmpty ?? false);
      selection = _isTransfer
          ? sameTransfer
              ? CategorySelection(old!.categoryId, old.subcategoryId)
              : const CategorySelection('transfers', 'transfers.self')
          : _chosen && _selection != null
              ? _selection!
              : _usesSplit
                  ? _splits.first.category!
                  : (await _suggest(merchant))?.to ?? CategoryResolver.defaultFor(isCredit: _isCredit);
      final scope = _scope ?? defaultScopeFor(accounts.where((a) => a.id == accountId).firstOrNull?.ownership);
      final signed = _isCredit ? -amount! : amount!;
      final note = _note.text.trim();
      final spread = _kind == _Kind.expense ? _spreadMonths : 1;
      final splits = !_usesSplit
          ? const <SplitLine>[]
          : [
              for (final s in _splits)
                SplitLine(
                  categoryId: s.category!.categoryId,
                  subcategoryId: s.category!.subcategoryId,
                  amount: parseAmount(s.amount.text)!,
                ),
            ];
      if (old != null) {
        // What the form does not show may have changed while it was open.
        final now = (ref.read(expensesStreamProvider).valueOrNull ?? const <Expense>[]).where((e) => e.id == old.id).firstOrNull;
        return notifier.updateExpense((now ?? old).copyWith(
          amount: signed,
          categoryId: selection.categoryId,
          subcategoryId: selection.subcategoryId,
          note: note,
          date: _date,
          method: _method,
          merchant: merchant,
          accountId: accountId,
          transferAccountId: _isTransfer ? _transferToId! : '',
          isCountedAsSpend: sameTransfer ? old.isCountedAsSpend : !_isTransfer && _counted,
          splits: splits,
          spreadMonths: spread,
          scope: scope,
          needsReview: false, // saving an edit confirms the transaction
        ));
      }
      return notifier.addExpense(Expense(
        id: _id,
        amount: signed,
        category: '',
        categoryId: selection.categoryId,
        subcategoryId: selection.subcategoryId,
        note: note,
        date: _date,
        method: _method,
        merchant: _isTransfer ? '' : merchant,
        accountId: accountId,
        transferAccountId: _isTransfer ? _transferToId! : '',
        createdAt: DateTime.now(),
        isCountedAsSpend: !_isTransfer && _counted,
        splits: splits,
        spreadMonths: spread,
        scope: scope,
      ));
    });
    if (!saved || !mounted) return;

    final name = ref.read(categoryRegistryProvider).leaf(selection.categoryId, selection.subcategoryId, isCredit: _isCredit).name;
    final shown = ref.read(moneyProvider)(amount!);
    var message = old != null
        ? 'Transaction updated'
        : _isTransfer
            ? '$shown transfer added'
            : '$shown ${_isCredit ? 'received' : 'spent'}, added to $name';
    if (await _learn(merchant, selection, name)) message = 'All payments at $merchant are now in $name';
    if (!mounted) return;
    showAppToast(context, message);
    Navigator.pop(context);
  }

  /// Remembers a category chosen by hand for later payments at [merchant], and
  /// offers to move earlier ones after an edit. True if those were moved. The
  /// transaction itself is saved by now, so a failure here changes nothing in it.
  Future<bool> _learn(String merchant, CategorySelection to, String name) async {
    final old = widget.expense;
    if (_isTransfer || _usesSplit || !_chosen || merchant.isEmpty) return false;
    if (old != null && old.categoryId == to.categoryId && old.subcategoryId == to.subcategoryId) return false;
    final notifier = ref.read(expenseNotifierProvider.notifier);
    await notifier.setMerchantRule(merchant, to);
    if (old == null || !mounted) return false;
    final changed = old.copyWith(merchant: merchant, amount: _isCredit ? -old.amount.abs() : old.amount.abs());
    final others = othersToMove(ref.read(expensesStreamProvider).valueOrNull ?? const [], changed, to);
    if (others.isEmpty) return false;
    final n = others.length;
    final all = await confirmDialog(
      context,
      title: 'Move your $n other $merchant payment${n == 1 ? '' : 's'} too?',
      message: 'New payments at $merchant will go to $name.',
      confirmLabel: n == 1 ? 'Move it too' : 'Move all',
      cancelLabel: 'Only this one',
      danger: false,
    );
    return all && await notifier.updateExpensesCategory(merchant, to, ids: {for (final o in others) o.id});
  }

  void _delete() {
    deleteWithUndo(context, ref, widget.expense!);
    Navigator.pop(context);
  }

  void _setKind(_Kind kind) {
    setState(() {
      _kind = kind;
      errors = {...errors}..remove('to')..remove('split');
      final sel = _selection;
      if (sel != null && (_isTransfer || !_fits(sel))) {
        _selection = null;
        _chosen = false;
      }
    });
    _showSuggestion();
  }

  Future<CategorySelection?> _pickCategory(CategorySelection? current) => showCategoryPicker(
        context,
        initial: current,
        kind: _isCredit ? CategoryKind.income : CategoryKind.expense,
      );

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const <Account>[];
    ref.watch(lastUsedAccountProvider);
    final accountId = _currentAccountId;
    final account = accounts.where((a) => a.id == accountId).firstOrNull;
    final asksScope = !_isTransfer && showsScopeToggle(account?.ownership);
    final others = accounts.where((a) => a.id != accountId).toList();
    final from = AccountField(
      label: _isTransfer ? 'From' : 'Account',
      accounts: accounts,
      selectedId: accountId,
      onChanged: (id) => setState(() {
        _accountId = id;
        errors = {...errors}..remove('to');
      }),
    );
    final date = SelectField.date(
      label: 'Date',
      value: daysUntil(_date) == 0 ? 'Today' : shortDate(_date),
      onTap: () async {
        final picked = await pickDay(context, initial: _date, last: appNow());
        if (picked != null && mounted) setState(() => _date = picked);
      },
    );

    return AppSheet(
      title: _editing ? 'Edit transaction' : 'Add transaction',
      busy: saving,
      isDirty: () => _snapshot() != _opened,
      footer: footer(
        onSave: _save,
        label: _editing ? 'Save changes' : 'Save',
        deleteLabel: _editing ? 'Delete transaction' : null,
        onDelete: _delete,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSegmented(
            options: const [(_Kind.expense, 'Expense'), (_Kind.income, 'Income'), (_Kind.transfer, 'Transfer')],
            selected: _kind,
            onChanged: _setKind,
          ),
          at(
            'amount',
            AmountField(
              controller: _amount,
              focusNode: focusOf('amount'),
              autofocus: !_editing,
              error: errors['amount'],
              onChanged: changed('amount'),
            ),
          ),
          fieldGap,
          if (_isTransfer) ...[
            at(
              'to',
              others.isEmpty
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [from, fieldGap, _needsAccount()],
                    )
                  : FieldPair(
                      from,
                      AccountField(
                        label: 'To',
                        accounts: others,
                        selectedId: _transferToId == accountId ? null : _transferToId,
                        error: errors['to'],
                        onChanged: (id) => setState(() {
                          _transferToId = id;
                          errors = {...errors}..remove('to');
                        }),
                      ),
                    ),
            ),
            fieldGap,
            date,
          ] else ...[
            at('split', _usesSplit ? _splitEditor() : _categoryChips()),
            fieldGap,
            _merchantField(),
            fieldGap,
            FieldPair(from, date),
          ],
          if (asksScope) ...[fieldGap, _scopeField(account)],
          const SizedBox(height: 4),
          MoreDetails(open: _showMore, onTap: () => setState(() => _showMore = !_showMore)),
          if (_showMore) ..._more(account, asksScope),
        ],
      ),
    );
  }

  Widget _needsAccount() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add another account to record a transfer.',
            style: AppTextStyles.label.copyWith(color: errors['to'] == null ? null : AppColors.expenseRed),
          ),
          Transform.translate(
            offset: const Offset(-12, 0),
            child: TextButton(
              onPressed: () => showAppSheet(context, (_) => const AddEditAccountSheet()),
              child: const Text('Add account'),
            ),
          ),
        ],
      );

  /// The last four categories used, one tap each, and all the others.
  Widget _categoryChips() {
    final registry = ref.watch(categoryRegistryProvider);
    final sel = _selection;
    final current = sel == null ? null : registry.leaf(sel.categoryId, sel.subcategoryId, isCredit: _isCredit);
    final recent = ref.watch(recentCategoriesProvider(_isCredit ? CategoryKind.income : CategoryKind.expense));
    final shown = [
      if (current != null && !recent.any((c) => c.id == current.id)) current,
      ...recent,
    ].take(4);
    final fallback = CategoryResolver.defaultFor(isCredit: _isCredit);
    final caption = current == null
        ? "Saved as ${registry.leaf(fallback.categoryId, fallback.subcategoryId, isCredit: _isCredit).name} if you don't choose one."
        : _chosen
            ? null
            : _fromRule
                ? 'From your rule for ${_merchant.text.trim()}'
                : 'Suggested';
    return LabeledField(
      label: 'Category',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final c in shown)
                AppChip(
                  label: c.name,
                  icon: c.id == current?.id ? Icons.check_outlined : null,
                  selected: c.id == current?.id,
                  onCard: true,
                  onTap: () => _choose(registry.selectionFor(c.id)),
                ),
              AppChip(
                label: 'All',
                spoken: 'All categories',
                selected: false,
                onCard: true,
                opensList: true,
                onTap: () async {
                  final picked = await _pickCategory(_selection);
                  if (picked != null && mounted) _choose(picked);
                },
              ),
            ],
          ),
          if (caption != null) Text(caption, style: AppTextStyles.caption),
        ],
      ),
    );
  }

  void _choose(CategorySelection to) => setState(() {
        _selection = to;
        _chosen = true;
      });

  /// Past merchants that match what is typed, newest first.
  List<String> _pastMerchants() {
    final typed = _merchant.text.trim().toLowerCase();
    if (typed.isEmpty || !_merchantFocus.hasFocus) return const [];
    final found = <String, String>{};
    for (final e in ref.watch(expensesStreamProvider).valueOrNull ?? const <Expense>[]) {
      final name = e.merchant.trim();
      final key = name.toLowerCase();
      if (key == typed || !key.contains(typed)) continue;
      found.putIfAbsent(key, () => name);
      if (found.length == 4) break;
    }
    return found.values.toList();
  }

  Widget _merchantField() {
    final past = _pastMerchants();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          label: 'Merchant',
          controller: _merchant,
          focusNode: _merchantFocus,
          hint: 'Such as Swiggy',
          optional: true,
          capitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
        ),
        if (past.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 8,
              children: [
                for (final m in past)
                  AppChip(
                    label: m,
                    selected: false,
                    onCard: true,
                    onTap: () {
                      _merchant.text = m;
                      // Losing focus looks up the category.
                      _merchantFocus.unfocus();
                    },
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// Personal or business. Above "More details" on business and mixed accounts,
  /// where it is likely to matter, and inside it on others.
  Widget _scopeField(Account? account) => LabeledField(
        label: 'For',
        child: AppSegmented(
          options: const [('personal', 'Personal'), ('business', 'Business')],
          selected: _scope ?? defaultScopeFor(account?.ownership),
          onChanged: (v) => setState(() => _scope = v),
        ),
      );

  List<Widget> _more(Account? account, bool scopeShownAbove) => [
        SelectField(
          label: 'Method',
          value: methodLabel(_method),
          onTap: () async {
            final picked = await pickOption<String>(
              context,
              title: 'Method',
              selected: _method,
              options: [
                for (final m in {..._methods, _method}) PickOption(m, methodLabel(m)),
              ],
            );
            if (picked != null && mounted) setState(() => _method = picked.value);
          },
        ),
        if (_kind == _Kind.expense) ...[
          fieldGap,
          SelectField(
            label: 'Count in budgets over',
            value: _spreadLabel(_spreadMonths),
            onTap: () async {
              final picked = await pickOption<int>(
                context,
                title: 'Count in budgets over',
                selected: _spreadMonths,
                options: [
                  for (final n in {1, 3, 6, 12, _spreadMonths}.toList()..sort()) PickOption(n, _spreadLabel(n)),
                ],
              );
              if (picked != null && mounted) setState(() => _spreadMonths = picked.value);
            },
          ),
        ],
        if (!_isTransfer && !scopeShownAbove) ...[fieldGap, _scopeField(account)],
        if (_kind == _Kind.expense && !_usesSplit) ...[fieldGap, _splitButton()],
        fieldGap,
        AppTextField(
          label: 'Note',
          controller: _note,
          optional: true,
          maxLines: 3,
          capitalization: TextCapitalization.sentences,
        ),
        if (!_isTransfer) ...[
          const SizedBox(height: 8),
          SwitchRow(
            title: _isCredit ? 'Count as income' : 'Count as spending',
            caption: _counted
                ? (_isCredit ? 'Included in your income' : 'Included in your spending and budgets')
                : (_isCredit ? 'Left out of your income' : 'Left out of your spending and budgets'),
            value: _counted,
            onChanged: (v) => setState(() => _counted = v),
          ),
        ],
      ];

  static String _spreadLabel(int months) => months == 1 ? 'This month only' : '$months months';

  Widget _splitButton() => LabeledField(
        label: 'Split between categories',
        optional: true,
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: () => setState(() {
              _splits
                ..add(_SplitDraft(category: _selection))
                ..add(_SplitDraft());
            }),
            child: const Text('Split'),
          ),
        ),
      );

  /// Takes the place of the category chips.
  Widget _splitEditor() {
    final registry = ref.watch(categoryRegistryProvider);
    final left = _splitLeft;
    // Worked out from what is being typed, which stays visible.
    const money = formatInr;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, s) in _splits.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SelectField(
                    label: 'Part ${i + 1}',
                    value: s.category == null
                        ? null
                        : registry.label(s.category!.categoryId, s.category!.subcategoryId),
                    placeholder: 'Category',
                    onTap: () async {
                      final picked = await _pickCategory(s.category);
                      if (picked != null && mounted) setState(() => s.category = picked);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppTextField.amount(
                    label: 'Amount',
                    controller: s.amount,
                    onChanged: changed('split'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 22),
                  child: IconButton(
                    tooltip: 'Remove part ${i + 1}',
                    icon: const Icon(Icons.close_outlined, size: 18, color: AppColors.textSecondary),
                    onPressed: () => setState(() {
                      _splits.removeAt(i).amount.dispose();
                      // One part is not a split.
                      if (_splits.length == 1) _splits.removeAt(0).amount.dispose();
                      errors = {...errors}..remove('split');
                    }),
                  ),
                ),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                left == null
                    ? 'Enter the amounts'
                    : left == 0
                        ? 'Adds up'
                        : left > 0
                            ? '${money(left)} left'
                            : '${money(-left)} too much',
                style: AppTextStyles.label.copyWith(color: left == null || left == 0 ? null : AppColors.expenseRed),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _splits.add(_SplitDraft())),
              child: const Text('Add part'),
            ),
          ],
        ),
        if (errors['split'] != null)
          Text(errors['split']!, style: AppTextStyles.caption.copyWith(color: AppColors.expenseRed)),
      ],
    );
  }
}
