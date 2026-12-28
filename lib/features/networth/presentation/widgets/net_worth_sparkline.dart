import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_motion.dart';
import '../../../../core/constants/app_text_styles.dart';
import '../../../../core/utils/dates.dart';
import '../../../../core/utils/money.dart';
import '../../models/net_worth.dart';

/// Net worth over time as one line; renders nothing with fewer than two points.
class NetWorthSparkline extends StatelessWidget {
  final List<NetWorthPoint> points;
  final double height;

  /// Shows the day and amount under a finger. Off while amounts are hidden.
  final bool interactive;

  const NetWorthSparkline({super.key, required this.points, this.height = 48, this.interactive = false});

  @override
  Widget build(BuildContext context) {
    if (points.length < 2) return const SizedBox.shrink();
    return Semantics(
      label: 'Chart of your net worth from ${spokenDate(parseDay(points.first.date))} to '
          '${spokenDate(parseDay(points.last.date))}',
      excludeSemantics: true,
      child: SizedBox(
        height: height,
        child: LineChart(
          duration: motion(context, AppMotion.page),
          LineChartData(
            gridData: const FlGridData(show: false),
            titlesData: const FlTitlesData(show: false),
            borderData: FlBorderData(show: false),
            lineTouchData: LineTouchData(
              enabled: interactive,
              touchTooltipData: LineTouchTooltipData(
                fitInsideHorizontally: true,
                fitInsideVertically: true,
                getTooltipColor: (_) => AppColors.primaryNavy,
                getTooltipItems: (spots) => [
                  for (final s in spots)
                    LineTooltipItem(
                      '${shortDate(parseDay(points[s.x.toInt()].date))}\n${formatInr(s.y)}',
                      AppTextStyles.caption.copyWith(color: Colors.white),
                    ),
                ],
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: [for (final (i, p) in points.indexed) FlSpot(i.toDouble(), p.netWorth)],
                isCurved: true,
                preventCurveOverShooting: true,
                color: AppColors.primaryNavy,
                barWidth: 2,
                dotData: const FlDotData(show: false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
