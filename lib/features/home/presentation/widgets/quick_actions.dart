import 'package:flutter/material.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_spacing.dart';
import '../../../../core/constants/app_text_styles.dart';

/// Four equal tiles for what people add most; two by two with large text.
class QuickActions extends StatelessWidget {
  final VoidCallback onAddCashSpend;
  final VoidCallback onScanSms;
  final VoidCallback onAddLoan;
  final VoidCallback onAddInvestment;

  const QuickActions({
    super.key,
    required this.onAddCashSpend,
    required this.onScanSms,
    required this.onAddLoan,
    required this.onAddInvestment,
  });

  static const double _gap = 8;

  @override
  Widget build(BuildContext context) {
    final tiles = [
      _Tile(Icons.payments_outlined, 'Cash', 'Add cash spend', onAddCashSpend),
      _Tile(Icons.sms_outlined, 'Scan SMS', 'Scan SMS', onScanSms),
      _Tile(Icons.handshake_outlined, 'Loan', 'Add loan', onAddLoan),
      _Tile(Icons.savings_outlined, 'Invest', 'Add investment', onAddInvestment),
    ];
    Widget row(List<Widget> items) => Row(
          children: [
            for (final (i, item) in items.indexed) ...[
              if (i > 0) const SizedBox(width: _gap),
              Expanded(child: item),
            ],
          ],
        );
    final large = MediaQuery.textScalerOf(context).scale(10) > 12.5;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
      child: large
          ? Column(children: [row(tiles.sublist(0, 2)), const SizedBox(height: _gap), row(tiles.sublist(2))])
          : row(tiles),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String spoken;
  final VoidCallback onTap;
  const _Tile(this.icon, this.label, this.spoken, this.onTap);

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: spoken,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: AppColors.primaryNavy),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: AppTextStyles.captionMedium.copyWith(color: AppColors.primaryNavy),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
