import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/constants/app_text_styles.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/services/amount_privacy.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/page_parts.dart';
import '../../core/widgets/section_card.dart';

/// "2026-27" for the IST financial year (1 Apr – 31 Mar) containing [now].
String fyOf(DateTime now) {
  final d = ist(now);
  final start = d.month >= 4 ? d.year : d.year - 1;
  return '$start-${((start + 1) % 100).toString().padLeft(2, '0')}';
}

/// Tax summary for an FY from the API (estimates; see fiscora-api src/tax).
final taxSummaryProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, fy) async {
  final dio = ref.read(syncApiClientProvider).dio;
  final res = await dio.get('/tax/summary', queryParameters: {'fy': fy});
  return Map<String, dynamic>.from(res.data as Map);
});

class TaxScreen extends ConsumerWidget {
  const TaxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fy = fyOf(appNow());
    return PushedPage(
      title: 'Tax helper, FY $fy',
      body: ref.watch(taxSummaryProvider(fy)).when(
            loading: () => const SkeletonList(),
            error: (_, __) => PageMessage.offline(
              message: 'The tax summary is worked out on the server. Check your connection.',
              onAction: () => ref.invalidate(taxSummaryProvider(fy)),
            ),
            data: (s) => RefreshIndicator(
              onRefresh: () => ref.refresh(taxSummaryProvider(fy).future).then((_) {}, onError: (_) {}),
              child: _content(context, ref.watch(moneyProvider), s),
            ),
          ),
    );
  }

  Widget _content(BuildContext context, Money money, Map<String, dynamic> s) {
    Map<String, dynamic> part(String key) => Map<String, dynamic>.from(s[key] as Map? ?? const {});
    String inr(Object? v) => money((v as num? ?? 0).round());
    final receipts = part('receipts');
    final setAside = part('setAside');
    final adv = part('advanceTax');
    final meters = (s['meters'] as List? ?? const []).cast<Map>();
    final schedule = (adv['schedule'] as List? ?? const []).cast<Map>();
    final nextDate = (adv['next'] as Map?)?['date'];
    final presumptive = s['presumptiveIncome'] as num?;
    final annual = adv['estimatedAnnualTax'] as num? ?? 0;
    final cash = '${((receipts['cashShare'] as num? ?? 0) * 100).toStringAsFixed(1)}%';
    final count = receipts['count'] as num? ?? 0;
    const gap = SizedBox(height: AppSpacing.cardGap);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
      children: [
        const InfoNote(
          'Estimates only, not tax advice. Verify on incometax.gov.in / cbic-gst.gov.in or with your CA.',
        ),
        gap,
        AppCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: HeroAmount(
            label: 'Set aside for tax',
            value: inr(setAside['amount']),
            caption: '${setAside['percent'] ?? 20}% of receipts',
          ),
        ),
        gap,
        SectionCard.rows(
          icon: Icons.receipt_long_outlined,
          title: 'Receipts',
          child: CardRows.plain(
            children: [
              AppRow(
                title: 'Business receipts',
                caption: '$count receipt${count == 1 ? '' : 's'}, ${money.percent(cash)} in cash',
                value: inr(receipts['gross']),
              ),
              AppRow(
                title: 'Presumptive income',
                caption: presumptive == null ? 'Not used in the regular regime' : 'Estimate, section ${s['regime']}',
                value: presumptive == null ? 'None' : inr(presumptive),
              ),
            ],
          ),
        ),
        if (meters.isNotEmpty) ...[
          gap,
          SectionCard.rows(
            icon: Icons.speed_outlined,
            title: 'Limits',
            child: CardRows.plain(children: [for (final m in meters) _meter(money, inr, m)]),
          ),
        ],
        gap,
        SectionCard.rows(
          icon: Icons.event_outlined,
          title: 'Advance tax',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppRow(title: 'Estimate for the year', value: inr(annual)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  adv['presumptiveRule'] == true
                      ? 'Presumptive (44AD/44ADA): you may pay all of it by 15 March.'
                      : 'Paid in parts: 15%, 45%, 75% and 100% of the year by each date.',
                  style: AppTextStyles.caption,
                ),
              ),
              for (final d in schedule) ...[
                const RowDivider(indent: AppSpacing.cardPadding),
                _instalment(inr, d, annual, isNext: d['date'] == nextDate),
              ],
            ],
          ),
        ),
        gap,
        AppCard(
          child: AppRow(
            title: 'TDS deducted',
            caption: 'Check against Form 26AS or AIS',
            value: inr(part('tds')['total']),
          ),
        ),
        gap,
        const InfoNote('Edit your tax profile and download the CSV for your CA on the web app.'),
      ],
    );
  }

  Widget _meter(Money money, String Function(Object?) inr, Map m) {
    final level = m['level'] as String?;
    final message = m['message'] == null ? null : maskAmountsIn(money.hidden, '${m['message']}');
    return AppRow(
      title: '${m['label']}',
      titleLines: 2,
      caption: '${inr(m['value'])} of ${inr(m['limit'])}${message == null ? '' : '\n$message'}',
      captionLines: 4,
      captionColor: switch (level) {
        'exceeded' => AppColors.expenseRed,
        'warning' => AppColors.warningText,
        _ => null,
      },
      value: money.percent('${m['percent']}%'),
      below: ShareBar(money.hidden ? null : (m['percent'] as num? ?? 0) / 100, over: level == 'exceeded'),
    );
  }

  Widget _instalment(String Function(Object?) inr, Map d, num annual, {required bool isNext}) {
    final date = parseDay('${d['date']}');
    final percent = d['cumulativePercent'] as num? ?? 0;
    final passed = daysUntil(date) < 0;
    return AppRow(
      title: shortDate(date),
      titleStyle: passed ? AppTextStyles.h3.copyWith(color: AppColors.textSecondary) : null,
      caption: '$percent% of the year${passed ? ', passed' : isNext ? ', next' : ''}',
      captionColor: isNext && !passed ? AppColors.primaryNavy : null,
      value: inr(annual * percent / 100),
      valueColor: passed ? AppColors.textSecondary : null,
    );
  }
}
