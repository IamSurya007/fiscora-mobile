import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_text_styles.dart';
import '../../../core/widgets/app_controls.dart';
import '../../../core/widgets/app_row.dart';
import '../../../core/widgets/app_sheet.dart';
import '../models/category.dart';
import '../services/category_providers.dart';
import '../services/category_registry.dart';
import '../services/recent_categories.dart';
import 'category_icon.dart';
import 'edit_category_sheet.dart';

/// Opens the category picker. Returns null if dismissed.
Future<CategorySelection?> showCategoryPicker(
  BuildContext context, {
  CategorySelection? initial,
  CategoryKind kind = CategoryKind.expense,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showAppSheet<CategorySelection>(context, (_) => CategoryPickerSheet(initial: initial, initialKind: kind));
}

class CategoryPickerSheet extends ConsumerStatefulWidget {
  final CategorySelection? initial;
  final CategoryKind initialKind;

  const CategoryPickerSheet({super.key, this.initial, this.initialKind = CategoryKind.expense});

  @override
  ConsumerState<CategoryPickerSheet> createState() => _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends ConsumerState<CategoryPickerSheet> {
  /// Fixed by the form that opened this.
  CategoryKind get _kind => widget.initialKind;
  String? _openParentId;
  final _search = TextEditingController();

  String get _query => _search.text.trim();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _pick(CategorySelection selection) => Navigator.pop(context, selection);

  Future<void> _create({String? parentId, String name = ''}) async {
    final registry = ref.read(categoryRegistryProvider);
    final parent = parentId == null ? null : registry.byId(parentId);
    final created = await showEditCategorySheet(context, parent: parent, kind: parent?.kind ?? _kind, name: name);
    if (created == null || !mounted) return;
    _pick(created.isParent ? CategorySelection(created.id) : CategorySelection(created.parentId!, created.id));
  }

  @override
  Widget build(BuildContext context) {
    final registry = ref.watch(categoryRegistryProvider);
    final parent = _openParentId == null ? null : registry.byId(_openParentId!);
    return AppSheet(
      title: parent?.name ?? 'Choose category',
      scrolls: false,
      onBack: parent == null ? null : () => setState(() => _openParentId = null),
      child: parent == null ? _root(registry) : _children(registry, parent),
    );
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Semantics(header: true, child: Text(text, style: AppTextStyles.labelMedium)),
      );

  Widget _row(Category c, {String? title, String? caption, required bool selected, required VoidCallback onTap, bool opens = false}) =>
      AppRow(
        leading: ExcludeSemantics(child: CategoryIcon(category: c)),
        title: title ?? c.name,
        caption: caption,
        selected: selected,
        onTap: onTap,
        chevron: opens,
        trailing: selected && !opens
            ? const SizedBox(width: 44, child: Icon(Icons.check_outlined, size: 20, color: AppColors.primaryNavy))
            : null,
      );

  Widget _add(String label, VoidCallback onTap) =>
      AppRow(leading: const IconBox(icon: Icons.add_outlined), title: label, onTap: onTap);

  Widget _root(CategoryRegistry registry) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: SearchField(
              controller: _search,
              hint: 'Search categories',
              onCard: true,
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(child: _query.isEmpty ? _all(registry) : _results(registry)),
        ],
      );

  Widget _all(CategoryRegistry registry) {
    final recent = ref.watch(recentCategoriesProvider(_kind));
    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        if (recent.isNotEmpty) ...[
          _heading('Recent'),
          for (final c in recent)
            _row(
              c,
              caption: c.parentId == null ? null : registry.byId(c.parentId!)?.name,
              selected: widget.initial?.leafId == c.id,
              onTap: () => _pick(registry.selectionFor(c.id)),
            ),
        ],
        _heading('All'),
        for (final p in registry.parents(kind: _kind))
          if (registry.childrenOf(p.id).isEmpty)
            _row(p, selected: widget.initial?.categoryId == p.id, onTap: () => _pick(CategorySelection(p.id)))
          else
            _row(
              p,
              caption: registry.childrenOf(p.id).map((c) => c.name).join(', '),
              selected: widget.initial?.categoryId == p.id,
              opens: true,
              onTap: () => setState(() => _openParentId = p.id),
            ),
        _add('New category', _create),
      ],
    );
  }

  Widget _results(CategoryRegistry registry) {
    final results = registry.search(_query, kind: _kind);
    // Hidden ones and those of the other kind have the name too.
    final exact = registry.all.any((c) => c.name.toLowerCase() == _query.toLowerCase());
    return ListView(
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      children: [
        for (final c in results)
          _row(
            c,
            caption: c.parentId == null ? null : registry.byId(c.parentId!)?.name,
            selected: widget.initial?.leafId == c.id,
            onTap: () => _pick(registry.selectionFor(c.id)),
          ),
        if (!exact) _add('Create "$_query"', () => _create(name: _query)),
      ],
    );
  }

  Widget _children(CategoryRegistry registry, Category parent) {
    final initial = widget.initial;
    return ListView(
      key: ValueKey(parent.id),
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        _row(
          parent,
          title: 'All of ${parent.name}',
          selected: initial?.categoryId == parent.id && !(initial?.hasSub ?? false),
          onTap: () => _pick(CategorySelection(parent.id)),
        ),
        for (final c in registry.childrenOf(parent.id))
          _row(c, selected: initial?.subcategoryId == c.id, onTap: () => _pick(CategorySelection(parent.id, c.id))),
        _add('Add subcategory', () => _create(parentId: parent.id)),
      ],
    );
  }
}
