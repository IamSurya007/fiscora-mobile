import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_text_styles.dart';
import '../../../core/services/amount_privacy.dart';
import '../../../core/utils/dates.dart';
import '../../../core/widgets/amount_text.dart';
import '../../../core/widgets/section_card.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';

/// A sliver of transactions, one card per day, with the date and that day's
/// spending above it. Every row is built only when it scrolls into view, also
/// within a day with hundreds of them.
class TransactionDays extends ConsumerWidget {
  /// Newest first.
  final List<Expense> expenses;
  final Widget Function(BuildContext context, Expense expense) itemBuilder;
  const TransactionDays({super.key, required this.expenses, required this.itemBuilder});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final money = ref.watch(moneyProvider);
    final items = <_Item>[];
    DateTime? day;
    _Item? header;
    for (final e in expenses) {
      final d = istDay(e.date);
      if (d != day) {
        if (items.isNotEmpty) items.last.last = true;
        day = d;
        header = _Item.header(e.date);
        items.add(header);
        items.add(_Item.row(e)..first = true);
      } else {
        items.add(_Item.row(e));
      }
      if (e.countsAsPersonalSpend) header!.spent += e.amount;
    }
    if (items.isNotEmpty) items.last.last = true;

    return SliverList.builder(
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        final e = item.expense;
        if (e != null) return CardSlice(first: item.first, last: item.last, child: itemBuilder(context, e));
        final spent = item.spent > 0 ? money(item.spent) : null;
        return Semantics(
          header: true,
          label: '${dayHeader(item.date!)}${spent == null ? '' : ', spent ${spokenAmounts(spent)}'}',
          excludeSemantics: true,
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, i == 0 ? 4 : 16, 20, 6),
            child: Row(
              children: [
                Expanded(child: Text(dayHeader(item.date!), style: AppTextStyles.captionMedium)),
                if (spent != null) AmountText(spent, style: AppTextStyles.captionMedium, alignment: Alignment.centerRight),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Item {
  final DateTime? date;
  final Expense? expense;
  double spent = 0;
  bool first = false;
  bool last = false;
  _Item.header(DateTime this.date) : expense = null;
  _Item.row(Expense this.expense) : date = null;
}
