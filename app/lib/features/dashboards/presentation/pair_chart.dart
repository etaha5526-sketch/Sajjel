import 'dart:math';

import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/features/dashboards/domain/dashboard_models.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

/// Two bars side by side for every day or month. The totals stand next to it
/// as text, so nothing is told by color alone.
class PairChart extends StatelessWidget {
  const new({
    required this.days,
    required this.byMonth,
    required this.first,
    required this.second,
    required this.amount,
    super.key,
  });

  final List<DayPair> days;
  final bool byMonth;

  /// Names of the two bars.
  final String first;
  final String second;
  final String Function(int value) amount;

  String _name(AppLocalizations l10n, DayPair d) => byMonth
      ? DateFormat.yMMMM(l10n.localeName).format(DateTime.parse(d.day))
      : l10n.day(d.day);

  @override
  Widget build(BuildContext context) {
    if (days.length < 2) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final top = days.fold(1, (m, d) => max(m, max(d.first, d.second)));
    // A label for the first, the middle and the last only: they never collide.
    final labels = {0, days.length ~/ 2, days.length - 1};
    BarChartRodData rod(int value, Color color) => BarChartRodData(
      toY: max(0, value).toDouble(),
      color: color,
      width: days.length > 16 ? 3 : 6,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
    );
    return Semantics(
      container: true,
      image: true,
      excludeSemantics: true,
      label: l10n.pairChart(
        first,
        second,
        _name(l10n, days.first),
        _name(l10n, days.last),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Wrap(
              spacing: 16,
              children: [
                _Legend(first, AppColors.chartFirst),
                _Legend(second, AppColors.chartSecond),
              ],
            ),
            // Time runs from left to right in Arabic too.
            Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                height: 180,
                child: BarChart(
                  duration: Duration.zero,
                  BarChartData(
                    maxY: top * 1.05,
                    borderData: FlBorderData(
                      border: Border(
                        bottom: BorderSide(color: theme.colorScheme.outline),
                      ),
                    ),
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      horizontalInterval: top / 4,
                      getDrawingHorizontalLine: (_) => FlLine(
                        color: theme.colorScheme.outlineVariant,
                        strokeWidth: 1,
                      ),
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      leftTitles: const AxisTitles(),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: MediaQuery.textScalerOf(context)
                              .scale(22),
                          getTitlesWidget: (value, meta) {
                            final i = value.toInt();
                            if (!labels.contains(i)) {
                              return const SizedBox.shrink();
                            }
                            final day = DateTime.parse(days[i].day);
                            return SideTitleWidget(
                              meta: meta,
                              fitInside: SideTitleFitInsideData.fromTitleMeta(
                                meta,
                              ),
                              child: Text(
                                byMonth
                                    ? '${day.month}/${day.year}'
                                    : '${day.day}/${day.month}',
                                style: small,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    barTouchData: BarTouchData(
                      touchExtraThreshold: const EdgeInsets.all(12),
                      touchTooltipData: BarTouchTooltipData(
                        fitInsideHorizontally: true,
                        fitInsideVertically: true,
                        getTooltipColor: (_) => theme.colorScheme.surface,
                        tooltipBorder: BorderSide(
                          color: theme.colorScheme.outline,
                        ),
                        getTooltipItem: (_, i, _, _) => BarTooltipItem(
                          '${_name(l10n, days[i])}\n'
                          '$first: ${amount(days[i].first)}\n'
                          '$second: ${amount(days[i].second)}',
                          small!.copyWith(color: theme.colorScheme.onSurface),
                          textDirection: Directionality.of(context),
                        ),
                      ),
                    ),
                    barGroups: [
                      for (final (i, d) in days.indexed)
                        BarChartGroupData(
                          x: i,
                          barRods: [
                            rod(d.first, AppColors.chartFirst),
                            rod(d.second, AppColors.chartSecond),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const new(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
      Flexible(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
    ],
  );
}
