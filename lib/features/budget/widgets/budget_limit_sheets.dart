import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_row.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/sheet_form.dart';
import '../../categories/models/category.dart';
import '../../categories/services/category_providers.dart';
import '../../categories/widgets/category_icon.dart';
import '../../expenses/services/expense_providers.dart';
import '../budget_summary.dart';

/// Every spending category with its monthly limit.
Future<void> showBudgetLimits(BuildContext context) => showAppSheet<void>(context, (_) => const BudgetLimitsSheet());

Future<void> showBudgetLimit(BuildContext context, Category category, double? limit) =>
    showAppSheet<void>(context, (_) => BudgetLimitSheet(category: category, limit: limit));

double? limitIn(Map<String, Map<String, dynamic>> budget, String categoryId) =>
    budget.containsKey(categoryId) ? (budget[categoryId]!['limit'] as num?)?.toDouble() ?? 0 : null;

class BudgetLimitsSheet extends ConsumerWidget {
  const BudgetLimitsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final budget = ref.watch(budgetProvider).valueOrNull ?? const {};
    final categories = ref.watch(categoryRegistryProvider).parents(kind: CategoryKind.expense);
    return AppSheet(
      title: 'Set limits',
      scrolls: false,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: categories.length,
        itemBuilder: (_, i) {
          final category = categories[i];
          final limit = limitIn(budget, category.id);
          final text = limit == null ? 'No limit' : (limit > 0 ? money(limit) : 'Tracking');
          return AppRow(
            leading: ExcludeSemantics(child: CategoryIcon(category: category)),
            title: category.name,
            value: text,
            valueColor: (limit ?? 0) > 0 ? null : AppColors.textSecondary,
            onTap: () => showBudgetLimit(context, category, limit),
          );
        },
      ),
    );
  }
}

/// The monthly limit of one category. [limit] is null when it has no budget.
class BudgetLimitSheet extends ConsumerStatefulWidget {
  final Category category;
  final double? limit;
  const BudgetLimitSheet({super.key, required this.category, this.limit});

  @override
  ConsumerState<BudgetLimitSheet> createState() => _BudgetLimitSheetState();
}

class _BudgetLimitSheetState extends ConsumerState<BudgetLimitSheet> with SheetForm {
  late final String _opened = (widget.limit ?? 0) > 0 ? amountInput(widget.limit!) : '';
  late final _amount = TextEditingController(text: _opened);

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    final limit = parseAmount(_amount.text);
    if (!check({
      if (limit == null)
        'limit': _amount.text.trim().isNotEmpty
            ? 'Enter an amount, such as 15,000'
            : widget.limit != null
                ? 'Enter a limit, or remove it below'
                : 'Enter a limit, such as 15,000',
    })) {
      return;
    }
    await _write((n) => n.updateBudgetLimit(widget.category.id, limit!), 'Limit for ${widget.category.name} saved');
  }

  Future<void> _remove() =>
      _write((n) => n.deleteBudgetCategory(widget.category.id), 'Budget for ${widget.category.name} removed');

  Future<void> _write(Future<bool> Function(ExpenseNotifier) change, String done) async {
    if (!await store(() => change(ref.read(expenseNotifierProvider.notifier))) || !mounted) return;
    ref.invalidate(budgetProvider);
    showAppToast(context, done);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final spent = spentIn(ref.watch(visibleExpensesProvider).valueOrNull ?? const [], widget.category.id, currentMonth());
    return AppSheet(
      title: widget.category.name,
      busy: saving,
      isDirty: () => _amount.text != _opened,
      footer: footer(
        onSave: _save,
        deleteLabel: widget.limit == null ? null : 'Remove budget',
        onDelete: _remove,
      ),
      child: at(
        'limit',
        AppTextField.amount(
          label: 'Monthly limit',
          controller: _amount,
          focusNode: focusOf('limit'),
          autofocus: true,
          helper: 'You have spent ${ref.watch(moneyProvider)(spent)} this month. Enter 0 to track without a limit.',
          error: errors['limit'],
          textInputAction: TextInputAction.done,
          onChanged: changed('limit'),
        ),
      ),
    );
  }
}
