import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/constants/app_text_styles.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/services/amount_privacy.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/amount_text.dart';
import '../../core/widgets/page_parts.dart';
import '../../core/widgets/section_card.dart';
import '../budget/budget_summary.dart';
import '../budget/widgets/budget_line_row.dart';
import '../categories/services/category_providers.dart';
import '../categories/widgets/category_icon.dart';
import '../expenses/services/expense_providers.dart';

/// Month in review from the API: totals vs last month, the categories that
/// moved most and the biggest purchases (same rules as the web page).
final monthReviewProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, month) async {
  final dio = ref.read(syncApiClientProvider).dio;
  final res = await dio.get('/insights/month-review', queryParameters: {'month': month});
  return Map<String, dynamic>.from(res.data as Map);
});

class MonthReviewScreen extends ConsumerStatefulWidget {
  const MonthReviewScreen({super.key});

  @override
  ConsumerState<MonthReviewScreen> createState() => _MonthReviewScreenState();
}

class _MonthReviewScreenState extends ConsumerState<MonthReviewScreen> {
  DateTime _month = currentMonth();

  String get _key => DateFormat('yyyy-MM').format(_month);

  /// A month in progress is compared with the same days of the month before.
  String _against(Map<String, dynamic> r) {
    final last = DateFormat('MMM').format(DateTime(_month.year, _month.month - 1));
    final days = r['daysElapsed'] as num?;
    if (r['comparedWith'] != 'sameDays' || days == null) return last;
    return days == 1 ? '1 $last' : '1 to $days $last';
  }

  String _change(num? pct, String against, Money money) {
    if (pct == null) return 'No figures for $against';
    if (money.hidden) return 'Compared with $against';
    if (pct == 0) return 'Same as $against';
    return '${pct.abs()}% ${pct > 0 ? 'more' : 'less'} than $against';
  }

  void _step(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));

  @override
  Widget build(BuildContext context) {
    final review = ref.watch(monthReviewProvider(_key));
    return PushedPage(
      title: 'Month review',
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: MonthStepper(
              month: _month,
              onPrevious: () => _step(-1),
              onNext: _month.isBefore(currentMonth()) ? () => _step(1) : null,
            ),
          ),
          Expanded(
            child: review.when(
              loading: () => const SkeletonList(),
              error: (_, __) => PageMessage.offline(
                message: 'The review is worked out on the server. Check your connection.',
                onAction: () => ref.invalidate(monthReviewProvider(_key)),
              ),
              data: _content,
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(Map<String, dynamic> r) {
    final money = ref.watch(moneyProvider);
    final registry = ref.watch(categoryRegistryProvider);
    final against = _against(r);
    final net = r['net'] as num? ?? 0;
    final rate = r['savingsRate'] as num?;
    final up = r['biggestUp'] as Map?;
    final down = r['biggestDown'] as Map?;
    final cats = (r['topCategories'] as List? ?? const []).cast<Map>();
    final biggest = (r['biggest'] as List? ?? const []).cast<Map>();
    final budget = ref.watch(budgetProvider).valueOrNull ?? const {};
    final budgets = budget.isEmpty
        ? const <BudgetLine>[]
        : BudgetSummary.of(ref.watch(visibleExpensesProvider).valueOrNull ?? const [], budget, _month)
            .lines
            .where((l) => l.limit > 0)
            .toList();
    String of(Map m, String key) => money((m[key] as num? ?? 0).abs());
    final notes = [
      if (up != null)
        (Icons.trending_up_outlined, '${up['name']} went up the most: ${of(up, 'spent')}, ${of(up, 'change')} more than $against.'),
      if (down != null)
        (Icons.trending_down_outlined, '${down['name']} dropped the most: ${of(down, 'spent')}, ${of(down, 'change')} less than $against.'),
      if (r['noSpendDays'] is num && r['dailyAverage'] is num)
        (Icons.today_outlined, 'About ${money((r['dailyAverage'] as num).round())} a day. You spent nothing on ${r['noSpendDays']} of ${r['daysElapsed']} days.'),
    ];
    const gap = SizedBox(height: AppSpacing.cardGap);

    return ListView(
      padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: HeroAmount(
                  label: 'Spent',
                  value: money(r['spent'] as num? ?? 0),
                  caption: _change(r['spentChangePct'] as num?, against, money),
                ),
              ),
              CardRows.plain(
                children: [
                  AppRow(
                    title: 'Income',
                    caption: _change(r['incomeChangePct'] as num?, against, money),
                    value: money(r['income'] as num? ?? 0),
                  ),
                  AppRow(
                    title: net >= 0 ? 'Saved' : 'Overspent',
                    caption: rate == null
                        ? 'No income recorded'
                        : net >= 0
                            ? '${money.percent('$rate%')} of income'
                            : 'More than you earned',
                    value: money(net.abs()),
                    valueColor: net >= 0 ? null : AppColors.expenseRed,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (notes.isNotEmpty) ...[
          gap,
          SectionCard.rows(
            icon: Icons.lightbulb_outlined,
            title: 'What changed',
            child: CardRows(
              indent: 44,
              children: [
                for (final (icon, text) in notes)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 18, color: AppColors.textSecondary),
                        const SizedBox(width: 10),
                        Expanded(child: PrivateText(text, style: AppTextStyles.bodyMedium)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (cats.isNotEmpty) ...[
          gap,
          SectionCard.rows(
            icon: Icons.donut_small_outlined,
            title: 'Categories',
            child: CardRows(
              children: [
                for (final c in cats)
                  AppRow(
                    leading: ExcludeSemantics(
                      child: CategoryIcon(category: registry.categoryOrFallback('${c['categoryId'] ?? 'misc'}')),
                    ),
                    title: '${c['name']}',
                    caption: c['share'] is num ? '${money.percent('${c['share']}%')} of spending' : null,
                    value: of(c, 'spent'),
                  ),
              ],
            ),
          ),
        ],
        if (budgets.isNotEmpty) ...[
          gap,
          SectionCard.rows(
            icon: Icons.speed_outlined,
            title: 'Budgets',
            child: CardRows(children: [for (final line in budgets) BudgetLineRow(line: line)]),
          ),
        ],
        if (biggest.isNotEmpty) ...[
          gap,
          SectionCard.rows(
            icon: Icons.shopping_bag_outlined,
            title: 'Biggest purchases',
            child: CardRows.plain(
              children: [
                for (final b in biggest)
                  AppRow(
                    title: '${b['merchant']}',
                    caption: '${shortDate(parseDay('${b['date']}'))}, ${b['category']}',
                    value: of(b, 'amount'),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
