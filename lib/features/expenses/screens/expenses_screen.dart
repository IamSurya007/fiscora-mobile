import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/widgets/transaction_tile.dart';
import '../../../features/accounts/services/account_providers.dart';
import '../../budget/widgets/budget_category_card.dart';
import '../../budget/widgets/budget_overview_card.dart';
import '../../categories/models/category.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/widgets/category_icon.dart';
import '../../expenses/models/expense_model.dart';
import '../../expenses/services/expense_providers.dart';
import 'add_expense_sheet.dart';
import '../models/ledger_rules.dart';
import '../widgets/delete_with_undo.dart';
import '../../bills/upcoming_bills_screen.dart';
import '../../insights/month_review_screen.dart';
import 'package:fiscora/core/utils/money.dart';
import 'package:fiscora/core/widgets/amount_text.dart';
import 'package:fiscora/core/services/amount_privacy.dart';

class ExpensesScreen extends ConsumerStatefulWidget {
  /// 0 = budget overview, 1 = transactions.
  final int initialTab;
  const ExpensesScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends ConsumerState<ExpensesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  DateTime _selectedMonth = DateTime.now();
  String? _filterCategory;
  String? _filterAccountId;

  /// Free-text search. When set it searches every month, not just the selected one.
  String _query = '';
  final _searchController = TextEditingController();

  /// [_firstOfMonth, start of next month): a row at 23:59:59.5 on the 31st
  /// used to show in both months.
  bool _inSelectedMonth(Expense e) =>
      !e.date.isBefore(_firstOfMonth) &&
      e.date.isBefore(DateTime(_selectedMonth.year, _selectedMonth.month + 1, 1));

  bool _matchesQuery(Expense e, String q) {
    final registry = ref.read(categoryRegistryProvider);
    final hay = [
      e.merchant,
      e.note,
      registry.label(e.categoryId, e.subcategoryId, isCredit: e.amount < 0),
      e.amount.abs().toStringAsFixed(0),
    ].join(' ').toLowerCase();
    return q.toLowerCase().split(RegExp(r'\s+')).every(hay.contains);
  }

  // Tracks which category card is expanded for inline budget editing
  String? _expandedCategory;
  final Map<String, TextEditingController> _limitControllers = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this, initialIndex: widget.initialTab);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    for (final c in _limitControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  DateTime get _firstOfMonth =>
      DateTime(_selectedMonth.year, _selectedMonth.month, 1);

  bool get _isCurrentMonth {
    final now = DateTime.now();
    return _selectedMonth.year == now.year && _selectedMonth.month == now.month;
  }

  void _prevMonth() => setState(() =>
      _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month - 1));

  void _nextMonth() {
    final next = DateTime(_selectedMonth.year, _selectedMonth.month + 1);
    if (!next.isAfter(DateTime.now())) {
      setState(() => _selectedMonth = next);
    }
  }

  TextEditingController _controllerFor(String category, double currentLimit) {
    return _limitControllers.putIfAbsent(
      category,
      () => TextEditingController(
        text: currentLimit > 0 ? currentLimit.toInt().toString() : '',
      ),
    );
  }

  Future<void> _saveBudgetLimit(String category, String rawText) async {
    final limit = double.tryParse(rawText.trim()) ?? 0.0;
    await ref
        .read(expenseNotifierProvider.notifier)
        .updateBudgetLimit(category, limit);
    ref.invalidate(budgetProvider);
    setState(() => _expandedCategory = null);
  }

  Future<void> _deleteBudgetCategory(String category) async {
    await ref
        .read(expenseNotifierProvider.notifier)
        .deleteBudgetCategory(category);
    ref.invalidate(budgetProvider);
    setState(() => _expandedCategory = null);
  }

  // ── Overview Tab ──────────────────────────────────────────────────────
  Widget _buildOverviewTab(
    List<Expense> monthExpenses,
    Map<String, Map<String, dynamic>> budget,
  ) {
    // Actual spending per parent category, and per subcategory within it.
    // Budgets are keyed by parent category id.
    final registry = ref.watch(categoryRegistryProvider);
    final spent = <String, double>{};
    final spentBySub = <String, Map<String, double>>{};
    // Split and spread transactions (possibly paid in earlier months) count
    // their share towards this month's budgets.
    final allForBudgets = ref.read(expensesStreamProvider).valueOrNull ?? monthExpenses;
    for (final e in allForBudgets) {
      if (e.splits.isEmpty && e.spreadMonths <= 1) continue;
      for (final part in e.budgetPartsFor(_selectedMonth).entries) {
        spent[part.key] = (spent[part.key] ?? 0) + part.value;
      }
    }
    for (final e in monthExpenses) {
      if (e.splits.isNotEmpty || e.spreadMonths > 1) continue; // counted above
      if (e.countsAsPersonalSpend) {
        spent[e.categoryId] = (spent[e.categoryId] ?? 0) + e.amount;
        if (e.subcategoryId.isNotEmpty) {
          final subs = spentBySub.putIfAbsent(e.categoryId, () => {});
          subs[e.subcategoryId] = (subs[e.subcategoryId] ?? 0) + e.amount;
        }
      }
    }

    final totalBudgeted = budget.values
        .fold(0.0, (s, v) => s + ((v['limit'] as num?)?.toDouble() ?? 0.0));
    // The headline is the sum of the category cards below it; other spending is
    // shown separately so the two always add up.
    double totalSpent = 0, unbudgeted = 0;
    for (final MapEntry(:key, :value) in spent.entries) {
      budget.containsKey(key) ? totalSpent += value : unbudgeted += value;
    }
    final income = monthExpenses.where((e) => e.countsAsPersonalIncome).fold(0.0, (s, e) => s - e.amount);
    // Days left including today.
    final daysLeft =
        DateTime(_selectedMonth.year, _selectedMonth.month + 1, 0).day - DateTime.now().day + 1;

    if (budget.isEmpty) {
      return _EmptyBudgetState(
        onSetBudget: () => _showAddCategorySheet(context, budget, spent),
      );
    }

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(
              top: AppSpacing.md,
              bottom: AppSpacing.lg,
            ),
            child: BudgetOverviewCard(
              totalBudgeted: totalBudgeted,
              totalSpent: totalSpent,
              unbudgetedSpent: unbudgeted,
              income: income,
            ),
          ),
        ),

        // Safe to spend: what's left across budgets for the rest of this month.
        if (_isCurrentMonth && totalBudgeted > 0)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenPadding, 0, AppSpacing.screenPadding, AppSpacing.lg),
              child: _SafeToSpend(
                left: totalBudgeted - totalSpent,
                daysLeft: daysLeft,
              ),
            ),
          ),

        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenPadding, 0,
              AppSpacing.screenPadding, AppSpacing.sm,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Categories', style: AppTextStyles.h2),
                GestureDetector(
                  onTap: () => setState(() => _expandedCategory = null),
                  child: Text(
                    'Set limits',
                    style: AppTextStyles.label.copyWith(
                      color: AppColors.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Category cards with inline editing
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final entry = budget.entries.toList()[index];
              final category = entry.key;
              final limit = (entry.value['limit'] as num?)?.toDouble() ?? 0.0;
              final actualSpent = spent[category] ?? 0.0;
              final isExpanded = _expandedCategory == category;
              final controller = _controllerFor(category, limit);
              final cat = registry.categoryOrFallback(category);
              final subs = (spentBySub[category]?.entries.toList() ?? [])
                ..sort((a, b) => b.value.compareTo(a.value));

              return Column(
                children: [
                  GestureDetector(
                    onTap: () => setState(() =>
                        _expandedCategory = isExpanded ? null : category),
                    child: BudgetCategoryCard(
                      category: cat.name,
                      leading: CategoryIcon(category: cat, size: 36),
                      spent: actualSpent,
                      limit: limit,
                      breakdown: [
                        for (final s in subs.take(3))
                          (registry.byId(s.key)?.name ?? '', s.value),
                      ],
                    ),
                  ),
                  // Inline limit editor
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeInOut,
                    child: isExpanded
                        ? Container(
                            margin: const EdgeInsets.fromLTRB(
                              AppSpacing.screenPadding, 0,
                              AppSpacing.screenPadding, 4,
                            ),
                            padding: const EdgeInsets.all(AppSpacing.md),
                            decoration: BoxDecoration(
                              color: AppColors.inputFill,
                              borderRadius: const BorderRadius.only(
                                bottomLeft: Radius.circular(AppSpacing.cardRadius),
                                bottomRight: Radius.circular(AppSpacing.cardRadius),
                              ),
                              border: Border.all(color: AppColors.borderLight),
                            ),
                            child: Row(
                              children: [
                                const Text('₹',
                                    style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: controller,
                                    keyboardType: TextInputType.number,
                                    autofocus: true,
                                    style: AppTextStyles.h3,
                                    decoration: InputDecoration(
                                      hintText: 'Monthly limit',
                                      hintStyle: AppTextStyles.caption,
                                      border: InputBorder.none,
                                      isDense: true,
                                    ),
                                    onSubmitted: (val) =>
                                        _saveBudgetLimit(category, val),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      color: AppColors.expenseRed, size: 22),
                                  tooltip: 'Remove budget',
                                  onPressed: () =>
                                      _deleteBudgetCategory(category),
                                ),
                                const SizedBox(width: 4),
                                TextButton(
                                  onPressed: () =>
                                      _saveBudgetLimit(category, controller.text),
                                  style: TextButton.styleFrom(
                                    backgroundColor: AppColors.primaryNavy,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 8),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  child: const Text('Save'),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              );
            },
            childCount: budget.length,
          ),
        ),

        // Add categories button
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.screenPadding),
            child: GestureDetector(
              onTap: () => _showAddCategorySheet(context, budget, spent),
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.cardSurface,
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                  border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.3),
                    width: 1.5,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.add_rounded,
                        size: 18, color: AppColors.accent),
                    const SizedBox(width: 6),
                    Text(
                      'Add category budget',
                      style: AppTextStyles.label.copyWith(
                        color: AppColors.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: 100)),
      ],
    );
  }

  void _showAddCategorySheet(
    BuildContext context,
    Map<String, Map<String, dynamic>> budget,
    Map<String, double> spent,
  ) {
    final budgetableCategories = ref.read(categoryRegistryProvider).parents(kind: CategoryKind.expense);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.72,
        decoration: const BoxDecoration(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          children: [
            const SizedBox(height: AppSpacing.md),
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
            Text('Set Category Budget', style: AppTextStyles.h2),
            Text(
              'Tap a category to set its monthly limit',
              style: AppTextStyles.caption,
            ),
            const Divider(height: AppSpacing.lg),
            Expanded(
              child: ListView.builder(
                itemCount: budgetableCategories.length,
                itemBuilder: (_, index) {
                  final cat = budgetableCategories[index];
                  final limit =
                      (budget[cat.id]?['limit'] as num?)?.toDouble() ?? 0.0;
                  final isTracked = budget.containsKey(cat.id);
                  return ListTile(
                    leading: CategoryIcon(category: cat, size: 38),
                    title: Text(cat.name, style: AppTextStyles.h3),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          limit > 0
                              ? '₹${const MoneyFormat().format(limit)}'
                              : isTracked
                                  ? 'Tracking'
                                  : 'No limit',
                          style: AppTextStyles.label.copyWith(
                            color: limit > 0
                                ? AppColors.incomeGreen
                                : AppColors.mutedText,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (isTracked) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded,
                                color: AppColors.expenseRed, size: 20),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _deleteBudgetCategory(cat.id);
                            },
                          ),
                        ],
                      ],
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      setState(() => _expandedCategory = cat.id);
                      // Ensure the category is in budget map
                      if (!budget.containsKey(cat.id)) {
                        ref
                            .read(expenseNotifierProvider.notifier)
                            .updateBudgetLimit(cat.id, 0.0);
                        ref.invalidate(budgetProvider);
                      }
                      _tabController.animateTo(0);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Transactions Tab ──────────────────────────────────────────────────
  Widget _buildTransactionsTab(List<Expense> allExpenses) {
    final hidden = ref.watch(pendingDeleteIdsProvider);
    final visible = allExpenses.where((e) => !hidden.contains(e.id)).toList();
    final searching = _query.trim().isNotEmpty;
    final monthExpenses = searching
        ? visible.where((e) => _matchesQuery(e, _query.trim())).toList()
        : visible.where(_inSelectedMonth).toList();

    var filtered = monthExpenses;
    if (_filterAccountId != null) {
      filtered =
          filtered.where((e) => e.accountId == _filterAccountId).toList();
    }
    final registry = ref.watch(categoryRegistryProvider);
    final filterId = _filterCategory;
    if (filterId != null) {
      filtered = filtered
          .where((e) => e.categoryId == filterId || e.subcategoryId == filterId)
          .toList();
    }
    // Parent whose subcategory chips are shown (the filter itself or its parent).
    final filterCat = filterId == null ? null : registry.byId(filterId);
    final openParentId = filterCat == null ? null : (filterCat.parentId ?? filterCat.id);
    final subFilters = openParentId == null ? const <Category>[] : registry.childrenOf(openParentId);

    final grouped = <String, List<Expense>>{};
    for (final e in filtered) {
      final key = DateFormat(e.date.year == DateTime.now().year ? 'EEE, d MMM' : 'EEE, d MMM yyyy').format(e.date);
      grouped.putIfAbsent(key, () => []).add(e);
    }
    final groupedKeys = grouped.keys.toList();

    // Same rules as Home and Budget: personal only, no transfers, nothing marked
    // "don't count". Business is totalled on its own line.
    final hideAmounts = ref.watch(hideAmountsProvider);
    String money(double v) => maskAmount(hideAmounts, '₹${const MoneyFormat().format(v)}');
    final totalOut = filtered.where((e) => e.countsAsPersonalSpend).fold(0.0, (s, e) => s + e.amount);
    final totalIn = filtered.where((e) => e.countsAsPersonalIncome).fold(0.0, (s, e) => s - e.amount);
    final business = filtered.where((e) => !e.isPersonal);
    final businessOut = business.where((e) => e.countsAsSpend).fold(0.0, (s, e) => s + e.amount);
    final businessIn = business.where((e) => e.countsAsIncome).fold(0.0, (s, e) => s - e.amount);

    return CustomScrollView(
      slivers: [
        // Search (all months)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenPadding, AppSpacing.md, AppSpacing.screenPadding, 0),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search all transactions',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: searching
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() {
                          _searchController.clear();
                          _query = '';
                        }),
                      )
                    : null,
                filled: true,
                fillColor: AppColors.inputFill,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),

        // Month selector (hidden while searching all months)
        if (!searching)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(
                  top: AppSpacing.md, bottom: AppSpacing.sm),
              child: _MonthSelector(
                month: _selectedMonth,
                onPrev: _prevMonth,
                onNext: _nextMonth,
              ),
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),

        // Month total chip
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.screenPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${filtered.length} transaction${filtered.length == 1 ? '' : 's'}',
                      style: AppTextStyles.caption,
                    ),
                    if (_filterCategory != null || _filterAccountId != null)
                      GestureDetector(
                        onTap: () => setState(() {
                          _filterCategory = null;
                          _filterAccountId = null;
                        }),
                        child: Text(
                          'Clear filters',
                          style: AppTextStyles.label.copyWith(
                              color: AppColors.accent,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                // Running totals of what is shown (like a spreadsheet's
                // status-bar sum), so filters and searches add up.
                Row(
                  children: [
                    Expanded(child: _ListTotal(label: 'Spent', value: money(totalOut), color: AppColors.expenseRed)),
                    const SizedBox(width: 12),
                    Expanded(child: _ListTotal(label: 'Income', value: money(totalIn), color: AppColors.incomeGreen)),
                  ],
                ),
                if (businessOut > 0 || businessIn > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Business, not included: ${money(businessOut)} out · ${money(businessIn)} in',
                    style: AppTextStyles.caption,
                  ),
                ],
              ],
            ),
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.sm)),

        // Account filter chips
        SliverToBoxAdapter(
          child: Consumer(
            builder: (context, ref, child) {
              final accounts =
                  ref.watch(accountsStreamProvider).valueOrNull ?? [];
              if (accounts.isEmpty) return const SizedBox.shrink();
              return SizedBox(
                height: 36,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.screenPadding),
                  itemCount: accounts.length + 1,
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      final isSelected = _filterAccountId == null;
                      return _FilterChip(
                        label: 'All',
                        isSelected: isSelected,
                        color: AppColors.primaryNavy,
                        onTap: () =>
                            setState(() => _filterAccountId = null),
                      );
                    }
                    final acc = accounts[i - 1];
                    final isSelected = _filterAccountId == acc.id;
                    return _FilterChip(
                      label: acc.name,
                      isSelected: isSelected,
                      color: Color(acc.colorValue),
                      icon: acc.type.icon,
                      onTap: () => setState(() =>
                          _filterAccountId = isSelected ? null : acc.id),
                    );
                  },
                ),
              );
            },
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xs)),

        // Category filter chips (parents; subcategories appear below once a
        // parent is chosen)
        SliverToBoxAdapter(
          child: SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.screenPadding),
              children: [
                for (final cat in registry.parents())
                  _FilterChip(
                    label: cat.name,
                    isSelected: openParentId == cat.id,
                    color: cat.colorValue,
                    icon: categoryIconData(cat.iconKey),
                    onTap: () => setState(() =>
                        _filterCategory = openParentId == cat.id ? null : cat.id),
                  ),
              ],
            ),
          ),
        ),
        if (subFilters.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.screenPadding),
                  children: [
                    for (final sub in subFilters)
                      _FilterChip(
                        label: sub.name,
                        isSelected: filterId == sub.id,
                        color: sub.colorValue,
                        icon: categoryIconData(sub.iconKey),
                        onTap: () => setState(() =>
                            _filterCategory = filterId == sub.id ? openParentId : sub.id),
                      ),
                  ],
                ),
              ),
            ),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),

        // Transaction list grouped by date
        if (filtered.isEmpty)
          SliverToBoxAdapter(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  children: [
                    const Icon(Icons.receipt_long_rounded, size: 36, color: AppColors.mutedText),
                    const SizedBox(height: AppSpacing.sm),
                    Text('No transactions', style: AppTextStyles.h3),
                    Text(
                      filterCat != null
                          ? 'in ${filterCat.name} this month'
                          : 'for this month',
                      style: AppTextStyles.caption,
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) {
                final key = groupedKeys[i];
                final txns = grouped[key]!;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.screenPadding,
                        AppSpacing.md,
                        AppSpacing.screenPadding,
                        AppSpacing.xs,
                      ),
                      child: Text(
                        key,
                        style: AppTextStyles.label.copyWith(
                          color: AppColors.mutedText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.screenPadding),
                      decoration: BoxDecoration(
                        color: AppColors.cardSurface,
                        borderRadius:
                            BorderRadius.circular(AppSpacing.cardRadius),
                        border: Border.all(color: AppColors.borderLight),
                      ),
                      child: Column(
                        children: [
                          for (int j = 0; j < txns.length; j++) ...[
                            Dismissible(
                              key: ValueKey('tx-${txns[j].id}'),
                              direction: DismissDirection.endToStart,
                              background: deleteSwipeBackground(),
                              onDismissed: (_) => deleteWithUndo(context, ref, txns[j]),
                              child: TransactionTile(
                                expense: txns[j],
                                onTap: () => showModalBottomSheet(
                                  context: context,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  builder: (_) =>
                                      AddExpenseSheet(expense: txns[j]),
                                ),
                              ),
                            ),
                            if (j < txns.length - 1)
                              const Divider(
                                height: 1,
                                indent: AppSpacing.screenPadding +
                                    44 +
                                    AppSpacing.md,
                                endIndent: AppSpacing.screenPadding,
                                color: AppColors.borderLight,
                              ),
                          ]
                        ],
                      ),
                    ),
                  ],
                );
              },
              childCount: groupedKeys.length,
            ),
          ),

        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final expensesAsync = ref.watch(expensesStreamProvider);
    final budgetAsync = ref.watch(budgetProvider);

    return Scaffold(
      backgroundColor: AppColors.pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Header ──────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenPadding,
                AppSpacing.lg,
                AppSpacing.screenPadding,
                0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.initialTab == 1 ? 'Transactions' : 'Budget', style: AppTextStyles.h1),
                  ),
                  IconButton(
                    tooltip: 'Month in review',
                    icon: const Icon(Icons.insights_rounded, color: AppColors.primaryNavy),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const MonthReviewScreen()),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Upcoming bills',
                    icon: const Icon(Icons.event_note_rounded, color: AppColors.primaryNavy),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const UpcomingBillsScreen()),
                    ),
                  ),
                ],
              ),
            ),

            // ── Tab bar ──────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenPadding,
                AppSpacing.md,
                AppSpacing.screenPadding,
                0,
              ),
              child: Container(
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.inputFill,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicator: BoxDecoration(
                    color: AppColors.primaryNavy,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  labelColor: Colors.white,
                  unselectedLabelColor: AppColors.mutedText,
                  labelStyle: AppTextStyles.label
                      .copyWith(fontWeight: FontWeight.w700),
                  tabs: const [
                    Tab(text: 'Overview'),
                    Tab(text: 'Transactions'),
                  ],
                ),
              ),
            ),

            // ── Tab content ───────────────────────────────────────────────
            Expanded(
              child: () {
                final allExpenses = expensesAsync.valueOrNull;
                if (allExpenses != null) {
                  final monthExpenses = allExpenses.where(_inSelectedMonth).toList();

                  final budget = budgetAsync.valueOrNull ?? {};

                  return TabBarView(
                    controller: _tabController,
                    children: [
                      // Overview tab
                      _buildOverviewTab(monthExpenses, budget),
                      // Transactions tab
                      _buildTransactionsTab(allExpenses),
                    ],
                  );
                }
                if (expensesAsync.hasError) {
                  return Center(
                    child: Text('Error: ${expensesAsync.error}', style: AppTextStyles.bodySmall),
                  );
                }
                return const Center(
                  child: CircularProgressIndicator(color: AppColors.accent),
                );
              }(),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Helpers ────────────────────────────────────────────────────────────────

class _FilterChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final Color color;
  final IconData? icon;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.isSelected,
    required this.color,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? color : AppColors.cardSurface,
          borderRadius: BorderRadius.circular(20),
          border:
              Border.all(color: isSelected ? color : AppColors.borderLight),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13,
                  color: isSelected ? Colors.white : AppColors.primaryNavy),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: AppTextStyles.caption.copyWith(
                color: isSelected ? Colors.white : AppColors.primaryNavy,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyBudgetState extends StatelessWidget {
  final VoidCallback onSetBudget;

  const _EmptyBudgetState({required this.onSetBudget});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.pie_chart_rounded,
                  size: 36, color: AppColors.accent),
            ),
            const SizedBox(height: AppSpacing.md),
            Text('No budgets set yet', style: AppTextStyles.h2),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Set monthly limits for categories\nyou want to track spending in.',
              textAlign: TextAlign.center,
              style: AppTextStyles.caption,
            ),
            const SizedBox(height: AppSpacing.lg),
            ElevatedButton.icon(
              onPressed: onSetBudget,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Set my first budget'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryNavy,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                    horizontal: 24, vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonthSelector extends StatelessWidget {
  final DateTime month;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  const _MonthSelector({
    required this.month,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final isCurrentMonth = month.year == DateTime.now().year &&
        month.month == DateTime.now().month;

    return Padding(
      padding:
          const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
      child: Row(
        children: [
          GestureDetector(
            onTap: onPrev,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: const Icon(Icons.chevron_left_rounded,
                  size: 20, color: AppColors.primaryNavy),
            ),
          ),
          Expanded(
            child: Center(
              child: Text(
                DateFormat('MMMM yyyy').format(month),
                style: AppTextStyles.h3,
              ),
            ),
          ),
          GestureDetector(
            onTap: isCurrentMonth ? null : onNext,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color:
                    isCurrentMonth ? AppColors.inputFill : AppColors.cardSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.borderLight),
              ),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: isCurrentMonth
                    ? AppColors.borderLight
                    : AppColors.primaryNavy,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "₹X safe to spend · about ₹Y a day" for the rest of the month.
class _ListTotal extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _ListTotal({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppTextStyles.caption),
          AmountText(value, style: AppTextStyles.h3.copyWith(color: color)),
        ],
      );
}

class _SafeToSpend extends StatelessWidget {
  final double left;
  final int daysLeft;
  const _SafeToSpend({required this.left, required this.daysLeft});

  @override
  Widget build(BuildContext context) {
    final fmt = const MoneyFormat();
    final over = left <= 0;
    final color = over ? AppColors.expenseRed : AppColors.incomeGreen;
    final days = daysLeft == 1 ? 'today is the last day' : '$daysLeft days left';
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
      ),
      child: Row(
        children: [
          Icon(over ? Icons.warning_amber_rounded : Icons.savings_rounded, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              over
                  ? 'Budget used up · $days this month'
                  : '₹${fmt.format(left)} safe to spend · about ₹${fmt.format((left / daysLeft).floor())} a day, $days',
              style: AppTextStyles.labelBold,
            ),
          ),
        ],
      ),
    );
  }
}
