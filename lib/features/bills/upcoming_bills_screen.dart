import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/providers/repository_providers.dart';
import '../../core/services/amount_privacy.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/page_parts.dart';
import '../../core/widgets/section_card.dart';

/// One expected payment: a detected subscription/recurring charge, a credit
/// card bill (from the card's due day) or a loan due date.
class UpcomingBill {
  final String kind; // recurring | card | loan
  final String name;
  final double amount;
  final DateTime dueDate;
  final String? cadence;

  UpcomingBill.fromJson(Map<String, dynamic> j)
      : kind = j['kind'] as String? ?? 'recurring',
        name = j['name'] as String? ?? '',
        amount = (j['amount'] as num? ?? 0).toDouble(),
        dueDate = parseDay(j['dueDate'] as String),
        cadence = j['cadence'] as String?;
}

/// Bills are worked out on the server from the full history, so this needs a
/// connection; offline the screen says so instead of showing a stale guess.
final upcomingBillsProvider = FutureProvider.autoDispose<List<UpcomingBill>>((ref) async {
  final dio = ref.read(syncApiClientProvider).dio;
  final res = await dio.get('/bills/upcoming', queryParameters: {'days': 45});
  final list = (res.data as List).cast<Map<String, dynamic>>();
  return list.map(UpcomingBill.fromJson).toList();
});

class UpcomingBillsScreen extends ConsumerWidget {
  const UpcomingBillsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bills = ref.watch(upcomingBillsProvider);
    return PushedPage(
      title: 'Upcoming bills',
      body: RefreshIndicator(
        // A failed refresh is shown by the page itself.
        onRefresh: () => ref.refresh(upcomingBillsProvider.future).then((_) {}, onError: (_) {}),
        child: bills.when(
          loading: () => const SkeletonList(),
          error: (_, __) => ScrollableMessage(
            child: PageMessage.offline(
              message: 'Bills are worked out on the server. Check your connection.',
              onAction: () => ref.invalidate(upcomingBillsProvider),
            ),
          ),
          data: (list) => list.isEmpty
              ? const ScrollableMessage(
                  child: PageMessage(
                    icon: Icons.event_available_outlined,
                    title: 'Nothing due',
                    message: 'No bills in the next 45 days. Subscriptions show up once Fiscora has seen them a few '
                        'times. Add a due day to a credit card to see its bill.',
                  ),
                )
              : _content(context, ref.watch(moneyProvider), list),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, Money money, List<UpcomingBill> list) {
    final overdue = list.where((b) => daysUntil(b.dueDate) < 0).toList();
    final week = list.where((b) => daysUntil(b.dueDate) >= 0 && daysUntil(b.dueDate) <= 7).toList();
    final later = list.where((b) => daysUntil(b.dueDate) > 7).toList();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 4, bottom: pageEnd(context)),
      children: [
        AppCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: HeroAmount(
            label: 'Due in the next 45 days',
            value: money(list.fold(0.0, (s, b) => s + b.amount)),
            caption: list.length == 1 ? '1 bill' : '${list.length} bills',
          ),
        ),
        for (final (title, icon, items) in [
          ('Overdue', Icons.error_outline_outlined, overdue),
          ('This week', Icons.event_outlined, week),
          ('Later', Icons.calendar_month_outlined, later),
        ])
          if (items.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.cardGap),
            SectionCard.rows(
              icon: icon,
              title: title,
              child: CardRows(children: [for (final b in items) _row(money, b)]),
            ),
          ],
      ],
    );
  }

  Widget _row(Money money, UpcomingBill b) => AppRow(
        leading: IconBox(
          icon: switch (b.kind) {
            'card' => Icons.credit_card_outlined,
            'loan' => Icons.handshake_outlined,
            _ => Icons.autorenew_outlined,
          },
        ),
        title: b.name,
        caption: '${dueLabel(b.dueDate)}, ${switch (b.kind) {
          'card' => 'card bill',
          'loan' => 'loan',
          _ => b.cadence ?? 'subscription',
        }}',
        captionColor: daysUntil(b.dueDate) < 0 ? AppColors.expenseRed : null,
        value: money(b.amount),
      );
}
