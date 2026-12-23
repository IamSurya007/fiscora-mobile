import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_spacing.dart';
import '../../accounts/services/account_providers.dart';
import '../../../core/providers/repository_providers.dart';
import '../../categories/models/category.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/services/category_resolver.dart';
import '../../categories/services/merchant_categorizer.dart';
import '../../categories/widgets/category_icon.dart';
import '../../categories/widgets/category_picker_sheet.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';
import '../services/expense_providers.dart';
import '../../accounts/models/account_model.dart';
import 'package:fiscora/core/utils/money.dart';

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

class _AddExpenseSheetState extends ConsumerState<AddExpenseSheet> {
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  final _merchantController = TextEditingController();
  final _amountFocus = FocusNode();

  CategorySelection? _selection;
  String? _selectedAccountId;
  String _selectedMethod = 'upi';
  DateTime _selectedDate = DateTime.now();
  bool _isSaving = false;
  bool _isCredit = false;

  /// Transfer between two of your own accounts (e.g. paying the card bill from
  /// savings). Neither spend nor income; moves money from one account to another.
  bool _isTransfer = false;
  String? _transferToId;
  bool _isCountedAsSpend = true;

  /// Budgets count this cost over this many months (yearly premium -> 12).
  int _spreadMonths = 1;

  /// Personal or business; null until chosen, then the account's default applies.
  String? _scope;

  final List<String> _methods = ['cash', 'upi', 'card'];
  final List<IconData> _methodIcons = [
    Icons.payments_rounded,
    Icons.smartphone_rounded,
    Icons.credit_card_rounded,
  ];

  @override
  void initState() {
    super.initState();
    final exp = widget.expense;
    if (exp != null) {
      final absAmount = exp.amount.abs();
      _amountController.text = absAmount == absAmount.toInt() ? absAmount.toInt().toString() : absAmount.toString();
      _noteController.text = exp.note;
      _merchantController.text = exp.merchant;
      _selection = CategorySelection(exp.categoryId, exp.subcategoryId);
      _selectedAccountId = exp.accountId;
      _selectedDate = exp.date;
      _selectedMethod = _methods.contains(exp.method.toLowerCase()) ? exp.method.toLowerCase() : 'upi';
      _isCredit = exp.amount < 0;
      _isTransfer = exp.transferAccountId.isNotEmpty;
      _transferToId = _isTransfer ? exp.transferAccountId : null;
      _isCountedAsSpend = exp.isCountedAsSpend;
      _spreadMonths = exp.spreadMonths;
      _scope = exp.scope;
    } else {
      if (widget.prefilledAmount != null && widget.prefilledAmount! > 0) {
        final amount = widget.prefilledAmount!;
        _amountController.text = amount == amount.toInt() ? amount.toInt().toString() : amount.toString();
      }
      if (widget.prefilledNote != null) {
        _noteController.text = widget.prefilledNote!;
      }
      if (widget.prefilledMerchant != null) {
        _merchantController.text = widget.prefilledMerchant!;
      }
      if (widget.prefilledCategory != null) {
        _selection = CategoryResolver.fromLegacyName(widget.prefilledCategory!);
      }
      if (widget.prefilledMethod != null && _methods.contains(widget.prefilledMethod!.toLowerCase())) {
        _selectedMethod = widget.prefilledMethod!.toLowerCase();
        if (_selectedMethod == 'cash') {
          _selectedAccountId = _cashAccountId;
        }
      }
      if (widget.prefilledIsCredit != null) {
        _isCredit = widget.prefilledIsCredit!;
      }
      // Auto-open numpad only in creation mode
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _amountFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    _merchantController.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  static const _cashAccountId = 'default_cash';

  /// "Cash Spend" saves to [_cashAccountId], which used to be referenced but
  /// never created, so cash spends changed no balance and showed under no
  /// account. Create it on first use.
  String _defaultScope(List<Account> accounts, String accountId) {
    final account = accounts.where((a) => a.id == accountId).firstOrNull;
    return defaultScopeFor(account?.ownership);
  }

  /// Personal/Business choice, offered only on business or mixed accounts.
  Widget _scopeToggle() {
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const <Account>[];
    if (accounts.isEmpty) return const SizedBox.shrink();
    final accountId = _selectedAccountId ?? accounts.first.id;
    final account = accounts.where((a) => a.id == accountId).firstOrNull;
    if (!showsScopeToggle(account?.ownership)) return const SizedBox.shrink();
    final scope = _scope ?? defaultScopeFor(account?.ownership);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        children: [
          Text('For', style: AppTextStyles.label),
          const SizedBox(width: AppSpacing.sm),
          for (final option in const ['personal', 'business'])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(option == 'personal' ? 'Personal' : 'Business'),
                selected: scope == option,
                onSelected: (_) => setState(() => _scope = option),
              ),
            ),
        ],
      ),
    );
  }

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

  Future<void> _save() async {
    final amountText = _amountController.text.trim().replaceAll(',', '');
    if (amountText.isEmpty) return;

    final amount = double.tryParse(amountText);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid amount')),
      );
      return;
    }

    final shownForTransfer = ref.read(accountsStreamProvider).valueOrNull ?? const [];
    final fromForTransfer =
        _selectedAccountId ?? (shownForTransfer.isNotEmpty ? shownForTransfer.first.id : 'default_bank');
    if (_isTransfer && (_transferToId == null || _transferToId == fromForTransfer)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick a different account to transfer to')),
      );
      return;
    }

    setState(() => _isSaving = true);

    final savedAmount = (_isCredit && !_isTransfer) ? -amount : amount;
    final cleanMerchant = _merchantController.text.trim();
    final expenseNotifier = ref.read(expenseNotifierProvider.notifier);
    // Save to the account the picker shows as selected (its first account by default).
    final shownAccounts = ref.read(accountsStreamProvider).valueOrNull ?? const [];
    final targetAccountId =
        _selectedAccountId ?? (shownAccounts.isNotEmpty ? shownAccounts.first.id : 'default_bank');
    if (targetAccountId == _cashAccountId) await _ensureCashAccount();
    final registry = ref.read(categoryRegistryProvider);

    // No explicit choice: merchant rule, then keyword guess, then default.
    var selection = _selection;
    if (selection == null && cleanMerchant.isNotEmpty) {
      final rule = await ref.read(expenseRepositoryProvider).getMerchantRule(cleanMerchant);
      selection = rule ?? MerchantCategorizer.categorize(cleanMerchant);
    }
    selection ??= CategoryResolver.defaultFor(isCredit: _isCredit);
    if (_isTransfer) {
      selection = const CategorySelection('transfers', 'transfers.self');
    }
    final label = registry.label(selection.categoryId, selection.subcategoryId, isCredit: _isCredit);
    final scope = _scope ?? _defaultScope(shownAccounts, targetAccountId);

    final oldExpense = widget.expense;
    if (oldExpense != null) {
      // EDIT MODE
      final updatedExpense = oldExpense.copyWith(
        amount: savedAmount,
        categoryId: selection.categoryId,
        subcategoryId: selection.subcategoryId,
        note: _noteController.text.trim(),
        date: _selectedDate,
        method: _selectedMethod,
        merchant: cleanMerchant,
        accountId: targetAccountId,
        transferAccountId: _isTransfer ? _transferToId! : '',
        isCountedAsSpend: _isTransfer ? false : _isCountedAsSpend,
        spreadMonths: (_isTransfer || _isCredit) ? 1 : _spreadMonths,
        scope: scope,
        needsReview: false, // saving an edit confirms the transaction
      );

      final categoryChanged = !_isTransfer &&
          _selection != null &&
          (oldExpense.categoryId != selection.categoryId ||
              oldExpense.subcategoryId != selection.subcategoryId);
      bool applyToAll = false;

      if (categoryChanged && cleanMerchant.isNotEmpty) {
        // Show dialog asking to apply categorization rule to all matching transactions
        applyToAll = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Apply rule to all?'),
                content: Text(
                  'Do you want to update all existing transactions at "$cleanMerchant" to "$label"?',
                  style: AppTextStyles.bodyMedium,
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text('Only This', style: AppTextStyles.labelBold.copyWith(color: AppColors.mutedText)),
                  ),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryNavy,
                      foregroundColor: Colors.white,
                    ),
                    child: Text('Update All', style: AppTextStyles.labelBold.copyWith(color: Colors.white)),
                  ),
                ],
              ),
            ) ??
            false;
      }

      // Perform database mutations
      if (applyToAll) {
        expenseNotifier.updateExpensesCategory(cleanMerchant, selection);
      }

      // Save auto-categorizer rule for future captures
      if (categoryChanged && cleanMerchant.isNotEmpty) {
        expenseNotifier.setMerchantRule(cleanMerchant, selection);
      }

      expenseNotifier.updateExpense(updatedExpense);

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              applyToAll
                  ? 'Updated all transactions at "$cleanMerchant" to $label'
                  : 'Transaction updated successfully',
            ),
            backgroundColor: AppColors.primaryNavy,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } else {
      // ADD MODE
      final expense = Expense(
        id: const Uuid().v4(),
        amount: savedAmount,
        category: '',
        categoryId: selection.categoryId,
        subcategoryId: selection.subcategoryId,
        note: _noteController.text.trim(),
        date: _selectedDate,
        method: _selectedMethod,
        merchant: cleanMerchant,
        accountId: targetAccountId,
        transferAccountId: _isTransfer ? _transferToId! : '',
        createdAt: DateTime.now(),
        isCountedAsSpend: _isTransfer ? false : _isCountedAsSpend,
        spreadMonths: (_isTransfer || _isCredit) ? 1 : _spreadMonths,
        scope: scope,
      );

      // Remember an explicit choice for this merchant (not a guess).
      if (!_isTransfer && cleanMerchant.isNotEmpty && _selection != null) {
        expenseNotifier.setMerchantRule(cleanMerchant, selection);
      }

      expenseNotifier.addExpense(expense);

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '₹${const MoneyFormat().format(amount)} ${_isCredit ? "received" : "spent"} added to $label',
            ),
            backgroundColor: AppColors.primaryNavy,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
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
    if (picked != null) setState(() => _selectedDate = picked);
  }

  Future<void> _openCategoryPicker() async {
    final picked = await showCategoryPicker(
      context,
      initial: _selection,
      kind: _isCredit ? CategoryKind.income : CategoryKind.expense,
    );
    if (picked != null && mounted) setState(() => _selection = picked);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height - MediaQuery.viewPaddingOf(context).top - AppSpacing.md,
      ),
      padding: EdgeInsets.only(top: AppSpacing.md, bottom: bottom + AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The form scrolls; Save stays visible above the keyboard.
          Flexible(child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag handle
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

          // Title, then a full-width Expense / Income / Transfer switch. They
          // used to share one row, which overflowed with the longer titles.
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isTransfer
                    ? (widget.expense != null ? 'Edit Transfer' : 'Add Transfer')
                    : widget.expense != null
                        ? (_isCredit ? 'Edit Income' : 'Edit Transaction')
                        : (_isCredit ? 'Add Income' : 'Add Expense'),
                style: AppTextStyles.h2,
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                decoration: BoxDecoration(
                  color: AppColors.inputFill,
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.all(2),
                child: Row(
                  children: [
                    Expanded(child: _typeTab(label: 'Expense', isSelected: !_isCredit && !_isTransfer, isCredit: false)),
                    Expanded(child: _typeTab(label: 'Income', isSelected: _isCredit && !_isTransfer, isCredit: true)),
                    Expanded(child: _transferTab()),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),

          // Amount input — large + prominent
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: AppColors.inputFill,
              borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Row(
              children: [
                Text(
                  '₹',
                  style: AppTextStyles.balanceLarge.copyWith(
                    fontSize: 32,
                    color: AppColors.primaryNavy,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: TextField(
                    controller: _amountController,
                    focusNode: _amountFocus,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                          RegExp(r'^\d+\.?\d{0,2}')),
                    ],
                    style: AppTextStyles.balanceLarge.copyWith(
                      fontSize: 32,
                      color: AppColors.primaryNavy,
                    ),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: '0',
                      hintStyle: TextStyle(
                        color: AppColors.borderLight,
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),

          // Account Selector
          Text(_isTransfer ? 'From' : 'Account', style: AppTextStyles.label),
          const SizedBox(height: AppSpacing.xs),
          Consumer(
            builder: (context, ref, child) {
              final accountsAsync = ref.watch(accountsStreamProvider);
              return accountsAsync.when(
                data: (accounts) {
                  if (accounts.isEmpty) return const SizedBox.shrink();
                  final activeAccountId = _selectedAccountId ?? accounts.first.id;
                  return SizedBox(
                    height: 40,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: accounts.length,
                      itemBuilder: (ctx, idx) {
                        final acc = accounts[idx];
                        final isSelected = activeAccountId == acc.id;
                        final accColor = Color(acc.colorValue);
                        return GestureDetector(
                          onTap: () {
                            setState(() => _selectedAccountId = acc.id);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            margin: const EdgeInsets.only(right: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: isSelected ? accColor : AppColors.inputFill,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isSelected ? accColor : AppColors.borderLight,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(acc.type.icon, size: 16, color: isSelected ? Colors.white : AppColors.primaryNavy),
                                const SizedBox(width: 6),
                                Text(
                                  acc.name,
                                  style: AppTextStyles.caption.copyWith(
                                    color: isSelected ? Colors.white : AppColors.primaryNavy,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
                loading: () => const SizedBox.shrink(),
                error: (_, __) => const SizedBox.shrink(),
              );
            },
          ),
          const SizedBox(height: AppSpacing.md),

          if (!_isTransfer) _scopeToggle(),

          if (_isTransfer) ...[
            Text('To', style: AppTextStyles.label),
            const SizedBox(height: AppSpacing.xs),
            _transferTargetChips(),
            const SizedBox(height: AppSpacing.md),
          ],

          if (!_isTransfer) ...[
          // Category Selection (Optional — defaults to Miscellaneous / Income)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Category', style: AppTextStyles.label),
              if (_selection != null)
                GestureDetector(
                  onTap: () => setState(() => _selection = null),
                  child: Text(
                    'Clear',
                    style: AppTextStyles.caption.copyWith(
                      color: AppColors.expenseRed,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              onTap: _openCategoryPicker,
              child: () {
                final registry = ref.watch(categoryRegistryProvider);
                final sel = _selection;
                if (sel == null) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.inputFill,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.add_circle_outline_rounded,
                            size: 18, color: AppColors.mutedText),
                        const SizedBox(width: 8),
                        Text(
                          'Choose Category',
                          style: AppTextStyles.bodyMedium.copyWith(
                            color: AppColors.mutedText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                final leaf = registry.leaf(sel.categoryId, sel.subcategoryId, isCredit: _isCredit);
                return Container(
                  padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
                  decoration: BoxDecoration(
                    color: leaf.colorValue.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: leaf.colorValue.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CategoryIcon(category: leaf, size: 30),
                      const SizedBox(width: 10),
                      Text(
                        registry.label(sel.categoryId, sel.subcategoryId, isCredit: _isCredit),
                        style: AppTextStyles.bodyMedium.copyWith(
                          color: AppColors.primaryNavy,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(Icons.edit_rounded, size: 14, color: AppColors.primaryNavy),
                    ],
                  ),
                );
              }(),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ],

          // Merchant + Note row
          Row(
            children: [
              Expanded(
                child: _InputField(
                  controller: _merchantController,
                  label: 'Merchant',
                  hint: 'e.g. Swiggy',
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _InputField(
                  controller: _noteController,
                  label: 'Note',
                  hint: 'Optional',
                ),
              ),
            ],
          ),

          const SizedBox(height: AppSpacing.md),

          // Date + Payment Method row
          Row(
            children: [
              // Date
              Expanded(
                child: GestureDetector(
                  onTap: _pickDate,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.inputFill,
                      borderRadius:
                          BorderRadius.circular(AppSpacing.chipRadius),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.calendar_today_rounded,
                            size: 16, color: AppColors.mutedText),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            DateFormat(_selectedDate.year == DateTime.now().year ? 'd MMM' : 'd MMM yyyy')
                                .format(_selectedDate),
                            style: AppTextStyles.bodyMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              // Payment method
              ...List.generate(
                3,
                (i) => Padding(
                  padding: EdgeInsets.only(
                      left: i == 0 ? AppSpacing.sm : AppSpacing.xs),
                  child: GestureDetector(
                    onTap: () =>
                        setState(() => _selectedMethod = _methods[i]),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _selectedMethod == _methods[i]
                            ? AppColors.accent
                            : AppColors.inputFill,
                        borderRadius:
                            BorderRadius.circular(AppSpacing.chipRadius),
                        border: Border.all(
                          color: _selectedMethod == _methods[i]
                              ? AppColors.accent
                              : AppColors.borderLight,
                        ),
                      ),
                      child: Icon(
                        _methodIcons[i],
                        size: 18,
                        color: _selectedMethod == _methods[i]
                            ? Colors.white
                            : AppColors.mutedText,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: AppSpacing.md),

          // ── Spread a big cost over several months' budgets ─────
          if (!_isTransfer && !_isCredit) ...[
            Text('Count in budgets over', style: AppTextStyles.label),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: 8,
              children: [
                for (final (months, label) in const [(1, 'This month'), (3, '3 months'), (6, '6 months'), (12, '12 months')])
                  ChoiceChip(
                    label: Text(label),
                    selected: _spreadMonths == months,
                    onSelected: (_) => setState(() => _spreadMonths = months),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
          ],

          // ── Spend / Income classification toggle ──────────────
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: _isCountedAsSpend
                  ? AppColors.inputFill
                  : (_isCredit
                      ? AppColors.incomeGreen.withValues(alpha: 0.06)
                      : AppColors.expenseRed.withValues(alpha: 0.06)),
              borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              border: Border.all(
                color: _isCountedAsSpend
                    ? AppColors.borderLight
                    : (_isCredit
                        ? AppColors.incomeGreen.withValues(alpha: 0.25)
                        : AppColors.expenseRed.withValues(alpha: 0.25)),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isCredit ? 'Count as income' : 'Count as spend',
                        style: AppTextStyles.h3,
                      ),
                      Text(
                        _isCredit
                            ? (_isCountedAsSpend
                                ? 'Included in monthly income totals'
                                : 'Excluded from monthly income totals')
                            : (_isCountedAsSpend
                                ? 'Included in budget & spend totals'
                                : 'Excluded from budget & spend totals'),
                        style: AppTextStyles.caption.copyWith(
                          color: _isCountedAsSpend
                              ? AppColors.mutedText
                              : (_isCredit
                                  ? AppColors.incomeGreen
                                  : AppColors.expenseRed),
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _isCountedAsSpend,
                  onChanged: (val) => setState(() => _isCountedAsSpend = val),
                  activeTrackColor: _isCredit ? AppColors.incomeGreen : AppColors.primaryNavy,
                  inactiveThumbColor: AppColors.mutedText,
                  inactiveTrackColor: AppColors.borderLight,
                ),
              ],
            ),
          ),

        ],
      ),
          )),
          const SizedBox(height: AppSpacing.sm),

          // Save button
          Container(
            width: double.infinity,
            height: 54,
            margin: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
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
                  : Text(
                      widget.expense != null
                          ? 'Save Changes'
                          : (_isTransfer ? 'Save Transfer' : _isCredit ? 'Save Income' : 'Save Expense'),
                      style: AppTextStyles.buttonText,
                    ),
            ),
          ),
          if (widget.expense != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: TextButton.icon(
                onPressed: _isSaving ? null : _confirmDelete,
                icon: const Icon(Icons.delete_outline_rounded, color: AppColors.expenseRed),
                label: Text(
                  'Delete transaction',
                  style: AppTextStyles.labelBold.copyWith(color: AppColors.expenseRed),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this transaction?'),
        content: const Text('It is removed from your totals and account balance on all devices.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: AppColors.expenseRed)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(expenseNotifierProvider.notifier).deleteExpense(widget.expense!.id);
    if (mounted) Navigator.pop(context);
  }

  Widget _transferTab() {
    return GestureDetector(
      onTap: () => setState(() {
        _isTransfer = true;
        _isCredit = false;
        _selection = null;
      }),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: _isTransfer ? AppColors.primaryNavy : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          'Transfer',
          style: AppTextStyles.caption.copyWith(
            color: _isTransfer ? Colors.white : AppColors.mutedText,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  /// "To" account chips for a transfer; the "From" account is not offered.
  Widget _transferTargetChips() {
    return Consumer(
      builder: (context, ref, child) {
        final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
        final fromId = _selectedAccountId ?? (accounts.isNotEmpty ? accounts.first.id : null);
        final targets = accounts.where((a) => a.id != fromId).toList();
        if (targets.isEmpty) {
          return Text('Add another account to record a transfer.', style: AppTextStyles.caption);
        }
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final acc in targets)
              ChoiceChip(
                label: Text(acc.name),
                avatar: Icon(acc.type.icon, size: 16),
                selected: _transferToId == acc.id,
                onSelected: (_) => setState(() => _transferToId = acc.id),
              ),
          ],
        );
      },
    );
  }

  Widget _typeTab({required String label, required bool isSelected, required bool isCredit}) {
    return GestureDetector(
      onTap: () {
        setState(() {
          _isCredit = isCredit;
          _isTransfer = false;
          // An expense category makes no sense on income and vice versa.
          final sel = _selection;
          if (sel != null) {
            final kind = ref.read(categoryRegistryProvider).categoryOrFallback(sel.categoryId).kind;
            if (kind != CategoryKind.transfer &&
                (kind == CategoryKind.income) != _isCredit) {
              _selection = null;
            }
          }
        });
      },
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? (isCredit ? AppColors.incomeGreen : AppColors.expenseRed)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: AppTextStyles.caption.copyWith(
            color: isSelected ? Colors.white : AppColors.mutedText,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _InputField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;

  const _InputField({
    required this.controller,
    required this.label,
    required this.hint,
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
          style: AppTextStyles.bodyMedium,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppTextStyles.caption,
            filled: true,
            fillColor: AppColors.inputFill,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: 12,
            ),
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
              borderSide: const BorderSide(color: AppColors.accent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
