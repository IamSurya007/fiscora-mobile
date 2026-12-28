import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../expenses/services/expense_providers.dart';
import '../models/category.dart';
import 'category_providers.dart';

/// Most recently used leaf categories of one kind, newest first, up to 4.
final recentCategoriesProvider = Provider.family<List<Category>, CategoryKind>((ref, kind) {
  final registry = ref.watch(categoryRegistryProvider);
  final expenses = ref.watch(expensesStreamProvider).valueOrNull ?? const [];
  final seen = <String>{};
  final result = <Category>[];
  for (final e in expenses) {
    final leaf = registry.leaf(e.categoryId, e.subcategoryId, isCredit: e.amount < 0);
    final parent = leaf.parentId == null ? leaf : registry.byId(leaf.parentId!);
    if (parent?.kind != kind || leaf.isHidden) continue;
    if (seen.add(leaf.id)) result.add(leaf);
    if (result.length == 4) break;
  }
  return result;
});
