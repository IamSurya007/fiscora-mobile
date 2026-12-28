import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/widgets/app_fields.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/color_swatches.dart';
import '../../../core/widgets/sheet_form.dart';
import '../data/category_taxonomy.g.dart';
import '../models/category.dart';
import '../services/category_providers.dart';
import 'category_icon.dart';

/// Create a category (pass [parent] for a subcategory) or edit [existing].
/// Returns the saved category, or null if cancelled.
Future<Category?> showEditCategorySheet(
  BuildContext context, {
  Category? existing,
  Category? parent,
  CategoryKind kind = CategoryKind.expense,
  String name = '',
}) =>
    showAppSheet<Category>(
      context,
      (_) => EditCategorySheet(existing: existing, parent: parent, kind: kind, name: name),
    );

/// Spoken names for [categoryColorPalette], in the same order.
const _colourNames = [
  'Orange', 'Amber', 'Yellow', 'Lime', 'Green', 'Emerald', 'Teal', 'Cyan', 'Sky blue', 'Blue', //
  'Indigo', 'Violet', 'Purple', 'Magenta', 'Pink', 'Rose', 'Red', 'Brown', 'Slate', 'Grey',
];

class EditCategorySheet extends ConsumerStatefulWidget {
  final Category? existing;
  final Category? parent;
  final CategoryKind kind;

  /// Filled in for a new category, e.g. from a search that found nothing.
  final String name;

  const EditCategorySheet({
    super.key,
    this.existing,
    this.parent,
    this.kind = CategoryKind.expense,
    this.name = '',
  });

  @override
  ConsumerState<EditCategorySheet> createState() => _EditCategorySheetState();
}

class _EditCategorySheetState extends ConsumerState<EditCategorySheet> with SheetForm {
  late final _name = TextEditingController(text: widget.existing?.name ?? widget.name);
  late String _iconKey = widget.existing?.iconKey ?? widget.parent?.iconKey ?? 'tag';
  late int _color = widget.existing?.color ?? widget.parent?.color ?? categoryColorPalette.first;
  late final _opened = (_name.text, _iconKey, _color);
  final _id = const Uuid().v4();

  bool get _isSub => (widget.existing?.parentId ?? widget.parent?.id) != null;

  @override
  void initState() {
    super.initState();
    _opened; // read it before anything changes
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Another category of the same group with this name. A name that was not
  /// changed is left alone.
  Category? _sameName(String name) {
    final wanted = name.toLowerCase();
    if (wanted == widget.existing?.name.trim().toLowerCase()) return null;
    final registry = ref.read(categoryRegistryProvider);
    final parentId = widget.existing?.parentId ?? widget.parent?.id;
    return (parentId == null
            ? registry.parents(includeHidden: true)
            : registry.childrenOf(parentId, includeHidden: true))
        .where((c) => c.id != widget.existing?.id && c.name.trim().toLowerCase() == wanted)
        .firstOrNull;
  }

  Future<void> _save() async {
    if (saving) return;
    final name = _name.text.trim();
    final taken = _sameName(name);
    if (!check({
      if (name.isEmpty) 'name': 'Enter a name',
      if (taken != null) 'name': 'You already have a ${_isSub ? 'subcategory' : 'category'} called ${taken.name}',
    })) {
      return;
    }

    final existing = widget.existing;
    final registry = ref.read(categoryRegistryProvider);
    final category = existing != null
        ? existing.copyWith(name: name, iconKey: _iconKey, color: _color)
        : Category(
            id: _id,
            name: name,
            iconKey: _iconKey,
            color: _color,
            kind: widget.parent?.kind ?? widget.kind,
            parentId: widget.parent?.id,
            // New categories go to the end of their group.
            sortOrder: (widget.parent == null
                    ? registry.parents(includeHidden: true)
                    : registry.childrenOf(widget.parent!.id, includeHidden: true))
                .fold<int>(0, (m, c) => c.sortOrder > m ? c.sortOrder : m) + 1,
          );
    final ok = await store(() async {
      await ref.read(categoryRepositoryProvider).saveCategory(category);
      return true;
    });
    if (ok && mounted) Navigator.pop(context, category);
  }

  @override
  Widget build(BuildContext context) {
    final preview = Category(id: 'preview', name: _name.text, iconKey: _iconKey, color: _color, kind: widget.kind);
    return AppSheet(
      title: widget.existing != null
          ? 'Edit ${_isSub ? 'subcategory' : 'category'}'
          : (_isSub ? 'New subcategory in ${widget.parent!.name}' : 'New category'),
      busy: saving,
      isDirty: () => (_name.text, _iconKey, _color) != _opened,
      footer: footer(onSave: _save, label: widget.existing != null ? 'Save changes' : 'Save'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 22),
                child: ExcludeSemantics(child: CategoryIcon(category: preview, size: 44)),
              ),
              const SizedBox(width: AppSpacing.gap),
              Expanded(
                child: at('name', AppTextField(
                  label: 'Name',
                  controller: _name,
                  autofocus: widget.existing == null && widget.name.isEmpty,
                  capitalization: TextCapitalization.sentences,
                  maxLength: 32,
                  focusNode: focusOf('name'),
                  error: errors['name'],
                  onChanged: changed('name'),
                )),
              ),
            ],
          ),
          fieldGap,
          LabeledField(
            label: 'Colour',
            child: ColorSwatches(
              colors: categoryColorPalette,
              names: _colourNames,
              selected: _color,
              onChanged: (c) => setState(() => _color = c),
            ),
          ),
          fieldGap,
          LabeledField(
            label: 'Icon',
            child: LayoutBuilder(builder: (context, box) => Wrap(
              children: [
                for (final key in categoryIconPalette)
                  Semantics(
                    button: true,
                    selected: _iconKey == key,
                    label: key.replaceAll('-', ' '),
                    excludeSemantics: true,
                    onTap: () => setState(() => _iconKey = key),
                    child: InkResponse(
                      radius: 24,
                      onTap: () => setState(() => _iconKey = key),
                      child: SizedBox(
                        // As many as fit, spread like the colours above.
                        width: box.maxWidth / (box.maxWidth / 46).floor(),
                        height: 48,
                        child: Center(child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: _iconKey == key ? AppColors.primaryNavy : AppColors.inputFill,
                            borderRadius: BorderRadius.circular(AppSpacing.iconRadius),
                          ),
                          child: Icon(
                            categoryIconData(key),
                            size: 18,
                            color: _iconKey == key ? Colors.white : AppColors.textSecondary,
                          ),
                        )),
                      ),
                    ),
                  ),
              ],
            )),
          ),
        ],
      ),
    );
  }
}
