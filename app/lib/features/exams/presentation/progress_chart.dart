import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/presentation/exam_providers.dart';
import 'package:centers_app/features/payments/presentation/payment_providers.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

/// Percentages of one subject's exams over time, oldest on the left. The
/// average line shows only where the server sent averages (never to students).
class ProgressChart extends StatelessWidget {
  const new({required this.exams, required this.self, super.key});

  /// Newest first, as loaded.
  final List<StudentExam> exams;

  /// The student looks at his own grades.
  final bool self;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final sat = [
      for (final e in exams.reversed)
        if (e.score != null) e,
    ];
    // One point is no progress; the list below shows it.
    if (sat.length < 2) return const SizedBox.shrink();
    final averages = sat.every((e) => e.average != null);
    LineChartBarData line(
      Color color,
      double? Function(StudentExam) value, {
      bool dashed = false,
    }) => LineChartBarData(
      spots: [
        for (final (i, e) in sat.indexed) FlSpot(i.toDouble(), value(e)!),
      ],
      color: color,
      dashArray: dashed ? const [6, 4] : null,
      dotData: FlDotData(
        show: !dashed,
        getDotPainter: (_, _, _, _) => FlDotCirclePainter(
          radius: 4,
          color: color,
          strokeWidth: 2,
          strokeColor: theme.colorScheme.surface,
        ),
      ),
    );
    final small = theme.textTheme.bodySmall;
    return Semantics(
      container: true,
      image: true,
      excludeSemantics: true,
      label: l10n.progressChart(
        l10n.day(sat.first.heldOn),
        l10n.day(sat.last.heldOn),
        gradePercent(sat.first.percent!),
        gradePercent(sat.last.percent!),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (averages)
              Wrap(
                spacing: 16,
                children: [
                  _Legend(
                    self ? l10n.myGradeLegend : l10n.hisGradeLegend,
                    AppColors.chartFirst,
                  ),
                  _Legend(
                    l10n.averageLegend,
                    AppColors.chartSecond,
                    dashed: true,
                  ),
                ],
              ),
            // Time runs from left to right in Arabic too, like the axis says.
            Directionality(
              textDirection: TextDirection.ltr,
              child: Column(
                spacing: 12,
                children: [
                  SizedBox(
                    height: 200,
                    child: LineChart(
                      // No animation: smooth on weak phones.
                      duration: Duration.zero,
                      LineChartData(
                        minY: 0,
                        maxY: 100,
                        borderData: FlBorderData(
                          border: Border(
                            bottom: BorderSide(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                        gridData: FlGridData(
                          drawVerticalLine: false,
                          horizontalInterval: 25,
                          getDrawingHorizontalLine: (_) => FlLine(
                            color: theme.colorScheme.outlineVariant,
                            strokeWidth: 1,
                          ),
                        ),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(),
                          rightTitles: const AxisTitles(),
                          bottomTitles: const AxisTitles(),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              interval: 25,
                              reservedSize: MediaQuery.textScalerOf(context)
                                  .scale(40),
                              getTitlesWidget: (value, _) =>
                                  Text('${value.toInt()}%', style: small),
                            ),
                          ),
                        ),
                        lineTouchData: LineTouchData(
                          touchTooltipData: LineTouchTooltipData(
                            fitInsideHorizontally: true,
                            fitInsideVertically: true,
                            getTooltipColor: (_) => theme.colorScheme.surface,
                            tooltipBorder: BorderSide(
                              color: theme.colorScheme.outline,
                            ),
                            getTooltipItems: (spots) => [
                              for (final s in spots)
                                LineTooltipItem(
                                  s.barIndex == (averages ? 1 : 0)
                                      ? '${sat[s.spotIndex].title}\n'
                                            '${gradePercent(s.y)}'
                                      : l10n.examAverageLine(gradePercent(s.y)),
                                  small!.copyWith(
                                    color: theme.colorScheme.onSurface,
                                  ),
                                  textDirection: Directionality.of(context),
                                ),
                            ],
                          ),
                        ),
                        lineBarsData: [
                          if (averages)
                            line(
                              AppColors.chartSecond,
                              (e) => e.averagePercent,
                              dashed: true,
                            ),
                          line(AppColors.chartFirst, (e) => e.percent),
                        ],
                      ),
                    ),
                  ),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: Text(l10n.day(sat.first.heldOn), style: small),
                      ),
                      Expanded(
                        child: Text(
                          l10n.day(sat.last.heldOn),
                          style: small,
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const new(this.text, this.color, {this.dashed = false});

  final String text;
  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      for (var i = 0; i < (dashed ? 2 : 1); i++)
        Container(width: dashed ? 8 : 22, height: 3, color: color),
      Flexible(child: Text(text)),
    ],
  );
}
