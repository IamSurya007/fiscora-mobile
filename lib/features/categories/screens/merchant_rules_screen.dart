import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_dialogs.dart';
import '../../../core/widgets/page_parts.dart';
import '../../../core/widgets/section_card.dart';
import '../../expenses/services/expense_providers.dart';
import '../models/category.dart';
import '../services/category_providers.dart';
import '../widgets/category_icon.dart';
import '../widgets/category_picker_sheet.dart';

/// The merchant -> category rules Fiscora has learned, to change or remove.
class MerchantRulesScreen extends ConsumerWidget {
  const MerchantRulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final registry = ref.watch(categoryRegistryProvider);
    return PushedPage(
      title: 'Merchant rules',
      body: ref.watch(merchantRulesProvider).when(
            loading: () => const SkeletonList(hero: false),
            error: (_, __) => PageMessage.error(
              title: "Couldn't load your rules.",
              onAction: () => ref.invalidate(merchantRulesProvider),
            ),
            data: (rules) => rules.isEmpty
                ? const PageMessage(
                    icon: Icons.rule_outlined,
                    title: 'No rules yet',
                    message: 'When you change the category for all transactions of a merchant, '
                        'Fiscora remembers it here for the next ones.',
                  )
                : ListView.builder(
                    padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
                    itemCount: rules.length,
                    itemBuilder: (context, i) {
                      final rule = rules[i];
                      final s = rule.selection;
                      void change() => _change(context, ref, rule.merchant, s);
                      return CardSlice(
                        first: i == 0,
                        last: i == rules.length - 1,
                        child: AppRow(
                          leading: ExcludeSemantics(
                            child: CategoryIcon(category: registry.leaf(s.categoryId, s.subcategoryId)),
                          ),
                          title: rule.merchant,
                          caption: registry.label(s.categoryId, s.subcategoryId),
                          onTap: change,
                          trailing: RowMenu(
                            tooltip: 'Options for ${rule.merchant}',
                            actions: [
                              (label: 'Change', onTap: change, danger: false),
                              (label: 'Delete', onTap: () => _delete(context, ref, rule.merchant), danger: true),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, String merchant) async {
    final notifier = ref.read(expenseNotifierProvider.notifier);
    final ok = await confirmDialog(
      context,
      title: 'Delete this rule?',
      message: 'New transactions from $merchant will be categorised automatically again. '
          'Existing ones keep their category.',
      confirmLabel: 'Delete',
    );
    if (ok) await notifier.deleteMerchantRule(merchant);
  }

  Future<void> _change(BuildContext context, WidgetRef ref, String merchant, CategorySelection current) async {
    final notifier = ref.read(expenseNotifierProvider.notifier);
    final picked = await showCategoryPicker(context, initial: current);
    if (picked == null) return;
    await notifier.setMerchantRule(merchant, picked);
    // Keep existing transactions from this merchant consistent with the rule.
    await notifier.updateExpensesCategory(merchant, picked);
  }
}
