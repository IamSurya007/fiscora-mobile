import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/constants/app_theme.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../models/category.dart';
import '../services/category_providers.dart';
import '../services/category_registry.dart';
import '../services/category_resolver.dart';
import '../widgets/category_icon.dart';
import '../widgets/category_picker_sheet.dart';
import '../widgets/edit_category_sheet.dart';

/// Add, rename, recolour, hide, reorder and delete categories.
class ManageCategoriesScreen extends ConsumerStatefulWidget {
  const ManageCategoriesScreen({super.key});

  @override
  ConsumerState<ManageCategoriesScreen> createState() => _ManageCategoriesScreenState();
}

class _ManageCategoriesScreenState extends ConsumerState<ManageCategoriesScreen> {
  CategoryKind _kind = CategoryKind.expense;
  final Set<String> _expanded = {};
  bool _moving = false;

  Future<void> _toggleHidden(Category c) async {
    await ref.read(categoryRepositoryProvider).saveCategory(c.copyWith(isHidden: !c.isHidden));
  }

  Future<void> _delete(CategoryRegistry registry, Category c) async {
    final fallback = c.parentId != null
        ? CategorySelection(c.parentId!)
        : CategoryResolver.defaultFor(isCredit: c.kind == CategoryKind.income);
    final fallbackLabel = registry.label(fallback.categoryId, fallback.subcategoryId);

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AppDialog(
        title: 'Delete "${c.name}"?',
        message: c.isParent
              ? 'Its subcategories are deleted too. Its transactions move to $fallbackLabel, or to a category you choose.'
              : 'Its transactions move to $fallbackLabel, or to a category you choose.',
        actions: [
          OutlinedButton(autofocus: true, onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'pick'), child: const Text('Choose category')),
          FilledButton(
            style: dangerButton,
            onPressed: () => Navigator.pop(ctx, 'fallback'),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;

    var target = fallback;
    if (choice == 'pick') {
      final picked = await showCategoryPicker(context, kind: c.kind);
      if (picked == null || !mounted) return;
      if (picked.categoryId == c.id || picked.subcategoryId == c.id) {
        showAppToast(context, 'Choose a category other than the one you are deleting.');
        return;
      }
      target = picked;
    }
    await ref.read(categoryRepositoryProvider).deleteCustomCategory(c.id, reassignTo: target);
  }

  /// Moves one category to [to] in the list and saves the new order.
  Future<void> _move(List<Category> all, int from, int to) async {
    if (_moving || to < 0 || to >= all.length || from == to) return;
    _moving = true;
    try {
      final list = [...all];
      list.insert(to, list.removeAt(from));
      final repo = ref.read(categoryRepositoryProvider);
      for (var i = 0; i < list.length; i++) {
        final wanted = i * 100;
        if (list[i].sortOrder != wanted) await repo.saveCategory(list[i].copyWith(sortOrder: wanted));
      }
    } finally {
      _moving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final registry = ref.watch(categoryRegistryProvider);
    final parents = registry.parents(kind: _kind, includeHidden: true);

    return PushedPage(
      title: 'Categories',
      actions: [
        TextButton(onPressed: () => showEditCategorySheet(context, kind: _kind), child: const Text('New category')),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
            child: AppSegmented<CategoryKind>(
              options: const [
                (CategoryKind.expense, 'Expense'),
                (CategoryKind.income, 'Income'),
                (CategoryKind.transfer, 'Transfer'),
              ],
              selected: _kind,
              onChanged: (k) => setState(() => _kind = k),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Text(
              'Hidden categories stay on old transactions but are not offered when picking.',
              style: AppTextStyles.caption,
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: EdgeInsets.only(bottom: pageEnd(context)),
              itemCount: parents.length,
              onReorder: (from, to) => _move(parents, from, to > from ? to - 1 : to),
              proxyDecorator: (child, _, _) => Material(color: Colors.transparent, child: child),
              itemBuilder: (_, i) {
                final p = parents[i];
                return CardSlice(
                  key: ValueKey(p.id),
                  first: i == 0,
                  last: i == parents.length - 1,
                  child: _parent(registry, parents, i, p),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _parent(CategoryRegistry registry, List<Category> parents, int i, Category p) {
    final children = registry.childrenOf(p.id, includeHidden: true);
    final open = _expanded.contains(p.id);
    final count = children.where((c) => !c.isHidden).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _row(
          p,
          caption: '$count subcategor${count == 1 ? 'y' : 'ies'}',
          onEdit: () => showEditCategorySheet(context, existing: p),
          onDelete: p.isSystem ? null : () => _delete(registry, p),
          moves: [
            if (i > 0) (label: 'Move up', onTap: () => _move(parents, i, i - 1), danger: false),
            if (i < parents.length - 1) (label: 'Move down', onTap: () => _move(parents, i, i + 1), danger: false),
          ],
          arrow: Semantics(
            expanded: open,
            child: IconButton(
              tooltip: open ? 'Hide subcategories of ${p.name}' : 'Show subcategories of ${p.name}',
              icon: Icon(open ? Icons.expand_less_outlined : Icons.expand_more_outlined, color: AppColors.textSecondary),
              onPressed: () => setState(() => open ? _expanded.remove(p.id) : _expanded.add(p.id)),
            ),
          ),
        ),
        if (open) ...[
          for (final c in children) ...[
            const RowDivider(),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: _row(
                c,
                onEdit: () => showEditCategorySheet(context, existing: c, parent: p),
                onDelete: c.isSystem ? null : () => _delete(registry, c),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => showEditCategorySheet(context, parent: p),
                child: const Text('Add subcategory'),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _row(
    Category c, {
    String? caption,
    required VoidCallback onEdit,
    VoidCallback? onDelete,
    List<MenuAction> moves = const [],
    Widget? arrow,
  }) =>
      AppRow(
        leading: ExcludeSemantics(child: Opacity(opacity: c.isHidden ? 0.4 : 1, child: CategoryIcon(category: c))),
        title: c.name,
        titleStyle: c.isHidden ? AppTextStyles.h3.copyWith(color: AppColors.textSecondary) : null,
        caption: [if (c.isHidden) 'Hidden', if (caption != null) caption, if (!c.isSystem) 'Custom'].join(', '),
        onTap: onEdit,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RowMenu(
              tooltip: 'Options for ${c.name}',
              actions: [
                (label: 'Edit', onTap: onEdit, danger: false),
                (label: c.isHidden ? 'Show' : 'Hide', onTap: () => _toggleHidden(c), danger: false),
                ...moves,
                if (onDelete != null) (label: 'Delete', onTap: onDelete, danger: true),
              ],
            ),
            if (arrow != null) arrow,
          ],
        ),
      );
}
