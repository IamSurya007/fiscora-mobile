import '../../categories/models/category.dart';
import '../models/expense_model.dart';
import '../models/ledger_rules.dart';

/// A category change made in one tap, with what is needed to take it back.
class CategoryMove {
  final CategorySelection to;

  /// The payments as they were, the changed one first.
  final List<Expense> before;

  /// '' when the payment has no merchant: then no rule was touched.
  final String merchant;

  /// The rule this merchant had, or null if it had none.
  final CategorySelection? ruleBefore;

  /// Whether the merchant's rule now points to [to].
  final bool ruleSaved;

  const CategoryMove({
    required this.to,
    required this.before,
    this.merchant = '',
    this.ruleBefore,
    this.ruleSaved = false,
  });

  CategoryMove withOthers(List<Expense> others) => CategoryMove(
        to: to,
        before: [...before, ...others],
        merchant: merchant,
        ruleBefore: ruleBefore,
        ruleSaved: ruleSaved,
      );
}

/// Other payments at the merchant of [e] that are filed elsewhere than [to].
/// Transfers, split payments and money in the other direction stay as they are.
List<Expense> othersToMove(Iterable<Expense> all, Expense e, CategorySelection to) {
  final merchant = e.merchant.trim().toLowerCase();
  if (merchant.isEmpty) return const [];
  return [
    for (final o in all)
      if (o.id != e.id &&
          o.merchant.trim().toLowerCase() == merchant &&
          !o.isTransfer &&
          o.transferAccountId.isEmpty &&
          o.splits.isEmpty &&
          (o.amount < 0) == (e.amount < 0) &&
          (o.categoryId != to.categoryId || o.subcategoryId != to.subcategoryId))
        o,
  ];
}
