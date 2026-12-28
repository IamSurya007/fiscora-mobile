import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_row.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/transaction_tile.dart';
import '../../accounts/services/account_providers.dart';
import '../../categories/models/category.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/services/recent_categories.dart';
import '../../categories/widgets/category_icon.dart';
import '../../categories/widgets/category_picker_sheet.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';
import '../screens/add_expense_sheet.dart';
import '../services/category_move.dart';
import '../services/expense_providers.dart';
import 'delete_with_undo.dart';

/// Opens the details of a transaction. A category change that can still be
/// undone when the sheet closes stays undoable in a message on the page.
Future<void> showTransactionDetails(BuildContext context, Expense expense) async {
  final messenger = ScaffoldMessenger.of(context);
  ({String message, Future<void> Function() undo})? open;
  await showAppSheet<void>(context, (_) => TransactionSheet(expense: expense, onUndoable: (u) => open = u));
  final left = open;
  if (left != null) toastOn(messenger, left.message, actionLabel: 'Undo', onAction: left.undo, undo: 'move');
}

class TransactionSheet extends ConsumerStatefulWidget {
  final Expense expense;

  /// Told what can still be undone, and null once nothing can.
  final ValueChanged<({String message, Future<void> Function() undo})?>? onUndoable;
  const TransactionSheet({super.key, required this.expense, this.onUndoable});

  @override
  ConsumerState<TransactionSheet> createState() => _TransactionSheetState();
}

class _TransactionSheetState extends ConsumerState<TransactionSheet> {
  static const _undoTime = Duration(seconds: 8);

  CategoryMove? _move;
  String _moved = '';
  Timer? _undoTimer;

  /// Payments the sheet offers to move too.
  List<Expense> _others = const [];
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _undoTimer?.cancel();
    super.dispose();
  }

  ExpenseNotifier get _notifier => ref.read(expenseNotifierProvider.notifier);

  Future<void> _run(Future<bool> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await change();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) _error = "Couldn't save that. Try again.";
    });
  }

  void _showMove(CategoryMove? move, [String message = '']) {
    _undoTimer?.cancel();
    setState(() {
      _move = move;
      _moved = message;
    });
    final notifier = _notifier;
    widget.onUndoable?.call(move == null ? null : (message: message, undo: () => notifier.undoMove(move)));
    if (move != null) _undoTimer = Timer(_undoTime, () => _showMove(null));
  }

  Future<void> _file(Expense e, CategorySelection to) => _run(() async {
        if (to.categoryId == e.categoryId && to.subcategoryId == e.subcategoryId) return true;
        final name = ref.read(categoryRegistryProvider).leaf(to.categoryId, to.subcategoryId).name;
        final move = await _notifier.moveCategory(e, to);
        if (move == null) return false;
        if (!mounted) return true;
        _showMove(move, 'Moved to $name.${move.ruleSaved ? ' New payments at ${move.merchant} will go there too.' : ''}');
        setState(() => _others = othersToMove(ref.read(expensesStreamProvider).valueOrNull ?? const [], e, to));
        return true;
      });

  Future<void> _pick(Expense e) async {
    final picked = await showCategoryPicker(
      context,
      initial: CategorySelection(e.categoryId, e.subcategoryId),
      kind: e.amount < 0 ? CategoryKind.income : CategoryKind.expense,
    );
    if (picked != null && mounted) await _file(e, picked);
  }

  Future<void> _moveAll() => _run(() async {
        final move = _move, others = _others;
        // The time to undo may have run out while the question was open.
        final all = await _notifier.moveOthers(move ?? CategoryMove(to: _filedTo, before: const [], merchant: _live.merchant.trim()), others);
        if (all == null) return false;
        if (!mounted) return true;
        final name = ref.read(categoryRegistryProvider).leaf(all.to.categoryId, all.to.subcategoryId).name;
        _showMove(all, 'Moved ${others.length + 1} payments to $name.');
        setState(() => _others = const []);
        return true;
      });

  CategorySelection get _filedTo => CategorySelection(_live.categoryId, _live.subcategoryId);

  Expense get _live =>
      (ref.read(expensesStreamProvider).valueOrNull ?? const []).where((e) => e.id == widget.expense.id).firstOrNull ?? widget.expense;

  /// Closes the sheet for good: nothing is left to undo.
  NavigatorState _leave() {
    widget.onUndoable?.call(null);
    return Navigator.of(context)..pop();
  }

  void _search(String merchant) {
    final request = ref.read(transactionsRequestProvider.notifier);
    _leave();
    request.state = (search: merchant, categoryId: null, month: null);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(expensesStreamProvider);
    final e = _live;
    final money = ref.watch(moneyProvider);
    final registry = ref.watch(categoryRegistryProvider);
    final accounts = ref.watch(accountsStreamProvider).valueOrNull ?? const [];
    String nameOf(String id) => accounts.where((a) => a.id == id).firstOrNull?.name ?? '';

    final isCredit = e.amount < 0;
    final isTransfer = e.isTransfer;
    final notCounted = !e.isCountedAsSpend && !isTransfer;
    final plain = money(e.amount.abs());
    final from = [nameOf(e.accountId), if (e.method.isNotEmpty) methodLabel(e.method)].where((s) => s.isNotEmpty).join(', ');
    final same = _sameMerchant(e);

    return AppSheet(
      title: transactionTitle(ref, e),
      subtitle: '${dayHeader(e.date)}, ${timeOfDay(e.date)}',
      leading: ExcludeSemantics(
        child: ExpenseCategoryIcon(
          categoryId: e.categoryId,
          subcategoryId: e.subcategoryId,
          isCredit: isCredit,
          muted: notCounted,
        ),
      ),
      footer: _footer(e),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AmountText(
            !money.hidden && isCredit && !notCounted && !isTransfer ? '+$plain' : plain,
            style: AppTextStyles.balanceLarge
                .copyWith(color: isCredit && !notCounted && !isTransfer ? AppColors.incomeGreen : null),
          ),
          if (e.needsReview)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_question(e.source), style: AppTextStyles.labelMedium.copyWith(color: AppColors.warningText)),
            ),
          if (isTransfer)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Moved between your own accounts, so it is not spending.', style: AppTextStyles.label),
            )
          else if (e.splits.isEmpty)
            _chips(e, registry.leaf(e.categoryId, e.subcategoryId, isCredit: isCredit)),
          const SizedBox(height: 4),
          FactLines(
            children: [
              if (!isTransfer && e.splits.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('Split in ${e.splits.length}', style: AppTextStyles.labelMedium),
                ),
                for (final l in e.splits) FactLine(registry.leaf(l.categoryId, l.subcategoryId).name, money(l.amount)),
              ],
              if (e.transferAccountId.isNotEmpty) ...[
                if (nameOf(e.accountId).isNotEmpty) FactLine('From', nameOf(e.accountId)),
                if (nameOf(e.transferAccountId).isNotEmpty) FactLine('To', nameOf(e.transferAccountId)),
              ] else if (from.isNotEmpty)
                FactLine(isCredit ? 'Received in' : 'Paid from', from),
              if (!e.isPersonal) const FactLine('For', 'Business'),
              if (!e.needsReview && _source(e.source) != null) FactLine('Added from', _source(e.source)!),
              if (e.note.isNotEmpty) FactLine('Note', maskAmountsIn(money.hidden, e.note)),
              if (e.spreadMonths > 1) FactLine('Budget', 'Spread over ${e.spreadMonths} months'),
              if (same.count >= 2)
                FactLine(
                  'At ${e.merchant} ${same.when}',
                  '${same.count} payments, ${money(same.total)}',
                  onTap: () => _search(e.merchant.trim()),
                ),
              if (!isTransfer)
                SwitchRow(
                  title: isCredit ? 'Count as income' : 'Count as spending',
                  value: e.isCountedAsSpend,
                  onChanged: _busy ? null : (v) => _run(() => _notifier.updateExpense(e.copyWith(isCountedAsSpend: v))),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _question(String source) => switch (source) {
        'sms' => 'Read from a bank SMS. Is this right?',
        'notification' => 'Read from a UPI app. Is this right?',
        'ocr' => 'Read from a receipt. Is this right?',
        _ => 'Is this right?',
      };

  static String? _source(String source) => switch (source) {
        'sms' => 'Bank SMS',
        'notification' => 'UPI app',
        'ocr' => 'Receipt',
        // Nothing to say about an entry somebody typed.
        'manual' || '' => null,
        _ => source[0].toUpperCase() + source.substring(1),
      };

  Widget _chips(Expense e, Category current) {
    final kind = e.amount < 0 ? CategoryKind.income : CategoryKind.expense;
    final registry = ref.watch(categoryRegistryProvider);
    final recent = ref.watch(recentCategoriesProvider(kind)).where((c) => c.id != current.id).take(2);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: LabeledField(
        label: 'Category',
        child: Wrap(
          spacing: 8,
          children: [
            AppChip(
              label: current.name,
              icon: Icons.check_outlined,
              selected: true,
              onCard: true,
              onTap: () => _pick(e),
            ),
            for (final c in recent)
              AppChip(label: c.name, selected: false, onCard: true, onTap: () => _file(e, registry.selectionFor(c.id))),
            AppChip(
              label: 'More',
              spoken: 'More categories',
              selected: false,
              onCard: true,
              opensList: true,
              onTap: () => _pick(e),
            ),
          ],
        ),
      ),
    );
  }

  /// Payments at the same merchant in the month of [e], this one included.
  ({int count, double total, String when}) _sameMerchant(Expense e) {
    final merchant = e.merchant.trim().toLowerCase();
    final day = ist(e.date);
    final month = DateTime(day.year, day.month);
    if (merchant.isEmpty || !e.countsAsSpend) return (count: 0, total: 0, when: '');
    final same = (ref.watch(visibleExpensesProvider).valueOrNull ?? const [])
        .where((o) => o.countsAsSpend && o.merchant.trim().toLowerCase() == merchant && inMonth(o.date, month));
    return (
      count: same.length,
      total: same.fold(0.0, (s, o) => s + o.amount),
      when: month == currentMonth() ? 'this month' : 'in ${DateFormat('MMMM').format(month)}',
    );
  }

  Widget _footer(Expense e) {
    final edit = OutlinedButton(
      style: sheetButton,
      onPressed: _busy
          ? null
          : () {
              final nav = _leave();
              showAddExpenseSheet(nav.context, expense: e);
            },
      child: const Text('Edit'),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[FormError(_error!), const SizedBox(height: 8)],
        if (_move != null) ...[
          SheetMessage(
            _moved,
            actionLabel: 'Undo',
            onAction: () => _run(() async {
              final ok = await _notifier.undoMove(_move!);
              if (ok && mounted) {
                _showMove(null);
                setState(() => _others = const []);
              }
              return ok;
            }),
          ),
          const SizedBox(height: 8),
        ],
        if (_others.isNotEmpty) _askOthers(e),
        SheetActions(
          main: e.needsReview
              ? FilledButton(
                  style: sheetButton,
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            try {
                              await _notifier.approveExpenses([e.id]);
                            } catch (_) {
                              return false;
                            }
                            if (mounted) _leave();
                            return true;
                          }),
                  child: const Text('Looks right'),
                )
              : edit,
          second: e.needsReview ? edit : null,
          danger: TextButton(
            style: dangerTextButton,
            onPressed: _busy
                ? null
                : () {
                    deleteWithUndo(context, ref, e);
                    _leave();
                  },
            child: const Text('Delete'),
          ),
        ),
      ],
    );
  }

  Widget _askOthers(Expense e) {
    final n = _others.length;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Move your $n other ${e.merchant.trim()} payment${n == 1 ? '' : 's'} too?', style: AppTextStyles.bodyMedium),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton(onPressed: _busy ? null : () => setState(() => _others = const []), child: const Text('Only this one')),
              TextButton(onPressed: _busy ? null : _moveAll, child: Text(n == 1 ? 'Move it too' : 'Move all')),
            ],
          ),
        ],
      ),
    );
  }
}
