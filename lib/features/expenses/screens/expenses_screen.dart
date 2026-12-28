import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_motion.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../../../core/widgets/sync_refresh.dart';
import '../../../core/widgets/transaction_tile.dart';
import '../../accounts/presentation/widgets/account_picker.dart';
import '../../accounts/services/account_providers.dart';
import '../../bills/upcoming_bills_screen.dart';
import '../../budget/widgets/budget_tab.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/widgets/category_icon.dart';
import '../../insights/month_review_screen.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';
import '../services/expense_providers.dart';
import '../widgets/delete_with_undo.dart';
import '../widgets/transaction_days.dart';
import 'add_expense_sheet.dart';

class ExpensesScreen extends ConsumerStatefulWidget {
  /// 0 = budget, 1 = transactions.
  final int initialTab;
  const ExpensesScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends ConsumerState<ExpensesScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this, initialIndex: widget.initialTab)
    ..addListener(() => setState(() {}));
  DateTime _month = currentMonth();
  String? _categoryId;
  String? _accountId;

  /// Free-text search. When set it searches every month, not just this one.
  final _search = TextEditingController();
  String get _query => _search.text.trim();

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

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

  void _previous() => setState(() => _month = DateTime(_month.year, _month.month - 1));

  /// Null on the current month: there is nothing to see in the future.
  VoidCallback? get _next => _month.isBefore(currentMonth())
      ? () => setState(() => _month = DateTime(_month.year, _month.month + 1))
      : null;

  void _clear() => setState(() {
        _categoryId = null;
        _accountId = null;
        _search.clear();
      });

  Future<void> _chooseAccount() async {
    final picked = await pickAccount(
      context,
      ref.read(accountsStreamProvider).valueOrNull ?? const [],
      title: 'Account',
      selectedId: _accountId ?? '',
      before: const [PickOption('', 'All accounts', leading: IconBox(icon: Icons.apps_outlined))],
    );
    if (picked != null && mounted) setState(() => _accountId = picked.value.isEmpty ? null : picked.value);
  }

  Future<void> _chooseCategory() async {
    final registry = ref.read(categoryRegistryProvider);
    final picked = await pickOption<String>(
      context,
      title: 'Category',
      selected: _categoryId ?? '',
      options: [
        const PickOption('', 'All categories', leading: IconBox(icon: Icons.apps_outlined)),
        for (final parent in registry.parents()) ...[
          PickOption(parent.id, parent.name, leading: CategoryIcon(category: parent)),
          for (final sub in registry.childrenOf(parent.id))
            PickOption(sub.id, sub.name, leading: CategoryIcon(category: sub, size: 28), indented: true),
        ],
      ],
    );
    if (picked != null && mounted) setState(() => _categoryId = picked.value.isEmpty ? null : picked.value);
  }

  /// Shows what a detail sheet asked for, e.g. all payments at a merchant.
  void _take(TransactionsRequest? request) {
    if (request == null) return;
    ref.read(transactionsRequestProvider.notifier).state = null;
    setState(() {
      _accountId = null;
      _categoryId = request.categoryId;
      _search.text = request.search ?? '';
      _month = request.month ?? _month;
    });
    _tabs.animateTo(1, duration: motion(context, AppMotion.page), curve: AppMotion.curve);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(transactionsRequestProvider, (_, request) => _take(request));
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TabHeader(
                title: 'Transactions',
                actions: [
                  IconButton(
                    tooltip: 'Month review',
                    icon: const Icon(Icons.bar_chart_outlined),
                    onPressed: () =>
                        Navigator.push(context, MaterialPageRoute(builder: (_) => const MonthReviewScreen())),
                  ),
                  IconButton(
                    tooltip: 'Upcoming bills',
                    icon: const Icon(Icons.calendar_today_outlined),
                    onPressed: () =>
                        Navigator.push(context, MaterialPageRoute(builder: (_) => const UpcomingBillsScreen())),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
                child: AppSegmented(
                  options: const [(0, 'Budget'), (1, 'Transactions')],
                  selected: _tabs.index,
                  onChanged: (i) => _tabs.animateTo(i, duration: motion(context, AppMotion.page), curve: AppMotion.curve),
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    SyncRefresh(child: BudgetTab(month: _month, onPrevious: _previous, onNext: _next)),
                    SyncRefresh(child: _transactions()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _transactions() {
    final async = ref.watch(visibleExpensesProvider);
    final all = async.valueOrNull;

    if (all == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8),
        children: [
          if (async.hasError)
            PageMessage.error(
              title: "Couldn't load your transactions.",
              onAction: () => ref.invalidate(expensesStreamProvider),
              inCard: true,
            )
          else
            const SkeletonList(rows: 6),
        ],
      );
    }

    final searching = _query.isNotEmpty;
    final categoryId = _categoryId;
    final shown = all
        .where((e) => searching ? _matchesQuery(e, _query) : inMonth(e.date, _month))
        .where((e) => _accountId == null || e.accountId == _accountId)
        .where((e) => categoryId == null || e.categoryId == categoryId || e.subcategoryId == categoryId)
        .toList();
    final filtered = categoryId != null || _accountId != null || searching;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverList.list(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
              child: SearchField(controller: _search, hint: 'Search all months', onChanged: (_) => setState(() {})),
            ),
            const SizedBox(height: 6),
            _totals(shown, searching),
            _filters(),
          ],
        ),
        if (shown.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: filtered
                  ? PageMessage(
                      icon: Icons.search_off_outlined,
                      title: 'No matches',
                      actionLabel: 'Clear filters',
                      onAction: _clear,
                      inCard: true,
                    )
                  : PageMessage(
                      icon: Icons.receipt_long_outlined,
                      title: 'Nothing recorded this month',
                      actionLabel: 'Add transaction',
                      onAction: () => showAddExpenseSheet(context),
                      inCard: true,
                    ),
            ),
          )
        else
          TransactionDays(
            expenses: shown,
            itemBuilder: (context, e) => Dismissible(
              key: ValueKey('tx-${e.id}'),
              direction: DismissDirection.endToStart,
              background: deleteSwipeBackground(),
              onDismissed: (_) => deleteWithUndo(context, ref, e),
              child: TransactionTile(expense: e),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: tabEnd(context))),
      ],
    );
  }

  /// Totals of the rows shown, so filters and searches add up. Same rules as
  /// Home and Budget: personal only, no transfers, nothing "not counted".
  Widget _totals(List<Expense> shown, bool searching) {
    final money = ref.watch(moneyProvider);
    double sum(bool Function(Expense) test) => shown.where(test).fold(0.0, (s, e) => s + e.amount.abs());
    final businessOut = sum((e) => !e.isPersonal && e.countsAsSpend);
    final businessIn = sum((e) => !e.isPersonal && e.countsAsIncome);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: searching
                ? SizedBox(
                    height: 44,
                    child: Center(
                      child: Text(
                        'Results for "$_query"',
                        style: AppTextStyles.buttonText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                : MonthStepper(month: _month, onPrevious: _previous, onNext: _next),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StatRow([
                  (label: 'Spent', value: money(sum((e) => e.countsAsPersonalSpend)), color: null),
                  (label: 'Income', value: money(sum((e) => e.countsAsPersonalIncome)), color: null),
                ]),
                if (businessOut > 0 || businessIn > 0) ...[
                  const SizedBox(height: 6),
                  PrivateText(
                    'Business, not included: ${[
                      if (businessOut > 0) '${money(businessOut)} out',
                      if (businessIn > 0) '${money(businessIn)} in',
                    ].join(', ')}',
                    style: AppTextStyles.caption,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _filters() {
    final registry = ref.watch(categoryRegistryProvider);
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
    final account = accounts.where((a) => a.id == _accountId).firstOrNull;
    final category = _categoryId == null ? null : registry.byId(_categoryId!);
    // A long account name must not push the other filters off the screen.
    Widget capped(Widget chip) => ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: chip);

    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding, vertical: 2),
        children: [
          AppChip(
            label: 'All',
            selected: _accountId == null && _categoryId == null,
            onTap: () => setState(() {
              _accountId = null;
              _categoryId = null;
            }),
          ),
          const SizedBox(width: 8),
          capped(AppChip(
            label: _accountId == null ? 'Account' : (account?.name ?? 'Account'),
            selected: _accountId != null,
            opensList: true,
            onTap: _chooseAccount,
            onClear: _accountId == null ? null : () => setState(() => _accountId = null),
          )),
          const SizedBox(width: 8),
          capped(AppChip(
            label: _categoryId == null ? 'Category' : (category?.name ?? 'Category'),
            selected: _categoryId != null,
            opensList: true,
            onTap: _chooseCategory,
            onClear: _categoryId == null ? null : () => setState(() => _categoryId = null),
          )),
        ],
      ),
    );
  }
}
