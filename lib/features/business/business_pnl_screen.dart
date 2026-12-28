import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/constants/app_text_styles.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/services/amount_privacy.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/page_parts.dart';
import '../../core/widgets/section_card.dart';
import '../categories/services/category_providers.dart';
import '../categories/widgets/category_icon.dart';

/// One expense category of the business P&L.
class PnlCategory {
  final String categoryId;
  final String name;
  final double total;
  final int count;
  const PnlCategory(this.categoryId, this.name, this.total, this.count);
}

/// Business profit and loss as computed by the API (GET /business/pnl).
class BusinessPnl {
  final double revenue;
  final double expenses;
  final double netProfit;
  final double ownerDraws;
  final double owedToYou;
  final List<PnlCategory> expensesByCategory;

  const BusinessPnl({
    required this.revenue,
    required this.expenses,
    required this.netProfit,
    required this.ownerDraws,
    required this.owedToYou,
    required this.expensesByCategory,
  });

  static double _n(Object? v) => (v as num?)?.toDouble() ?? 0;

  factory BusinessPnl.fromJson(Map<String, dynamic> json) => BusinessPnl(
        revenue: _n(json['revenue']),
        expenses: _n(json['expenses']),
        netProfit: _n(json['netProfit']),
        ownerDraws: _n(json['ownerDraws']),
        owedToYou: _n(json['owedToYou']),
        expensesByCategory: [
          for (final c in (json['expensesByCategory'] as List? ?? const []).cast<Map>())
            PnlCategory(
              '${c['categoryId'] ?? ''}',
              '${c['category'] ?? c['categoryId'] ?? 'Other'}',
              _n(c['total']),
              (c['count'] as num?)?.toInt() ?? 0,
            ),
        ],
      );
}

final businessPnlProvider =
    FutureProvider.autoDispose.family<BusinessPnl, String>((ref, month) async {
  final dio = ref.read(syncApiClientProvider).dio;
  final res = await dio.get('/business/pnl', queryParameters: {'month': month});
  return BusinessPnl.fromJson(Map<String, dynamic>.from(res.data as Map));
});

/// Business P&L for a month: revenue, expenses by category, net profit, what
/// you drew out and what the business owes you.
class BusinessPnlScreen extends ConsumerStatefulWidget {
  const BusinessPnlScreen({super.key});

  @override
  ConsumerState<BusinessPnlScreen> createState() => _BusinessPnlScreenState();
}

class _BusinessPnlScreenState extends ConsumerState<BusinessPnlScreen> {
  DateTime _month = currentMonth();

  String get _key => DateFormat('yyyy-MM').format(_month);
  void _step(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));

  @override
  Widget build(BuildContext context) => PushedPage(
        title: 'Business',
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
              child: ref.watch(businessPnlProvider(_key)).when(
                    loading: () => const SkeletonList(),
                    error: (_, __) => PageMessage.offline(
                      message: 'The business summary is worked out on the server. Check your connection.',
                      onAction: () => ref.invalidate(businessPnlProvider(_key)),
                    ),
                    data: (p) => RefreshIndicator(
                      onRefresh: () => ref.refresh(businessPnlProvider(_key).future).then((_) {}, onError: (_) {}),
                      child: _content(p),
                    ),
                  ),
            ),
          ],
        ),
      );

  Widget _content(BusinessPnl p) {
    final money = ref.watch(moneyProvider);
    final registry = ref.watch(categoryRegistryProvider);
    String inr(num v) => money(v.round());
    const gap = SizedBox(height: AppSpacing.cardGap);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
      children: [
        AppCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HeroAmount(
                label: p.netProfit >= 0 ? 'Net profit' : 'Net loss',
                value: inr(p.netProfit.abs()),
                color: p.netProfit >= 0 ? null : AppColors.expenseRed,
              ),
              const SizedBox(height: AppSpacing.md),
              StatRow([
                (label: 'Revenue', value: inr(p.revenue), color: null),
                (label: 'Expenses', value: inr(p.expenses), color: null),
              ]),
            ],
          ),
        ),
        gap,
        if (p.expensesByCategory.isEmpty)
          SectionCard(
            icon: Icons.receipt_long_outlined,
            title: 'Expenses by category',
            child: Text(
              'No business expenses this month. Mark a transaction as Business, or set an account to Business.',
              style: AppTextStyles.label,
            ),
          )
        else
          SectionCard.rows(
            icon: Icons.receipt_long_outlined,
            title: 'Expenses by category',
            child: CardRows(
              children: [
                for (final c in p.expensesByCategory)
                  AppRow(
                    leading: ExcludeSemantics(child: CategoryIcon(category: registry.categoryOrFallback(c.categoryId))),
                    title: c.name,
                    caption: c.count > 0 ? '${c.count} transaction${c.count == 1 ? '' : 's'}' : null,
                    value: inr(c.total),
                  ),
              ],
            ),
          ),
        gap,
        SectionCard.rows(
          icon: Icons.swap_horiz_outlined,
          title: 'Between you and the business',
          child: CardRows.plain(
            children: [
              AppRow(
                title: 'Owner draws',
                caption: 'Moved from business to personal accounts',
                captionLines: 2,
                value: inr(p.ownerDraws),
              ),
              AppRow(
                title: 'Owed to you',
                caption: 'Business expenses you paid from personal accounts',
                captionLines: 2,
                value: inr(p.owedToYou),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
