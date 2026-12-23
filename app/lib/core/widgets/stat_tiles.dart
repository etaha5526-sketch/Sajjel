import 'dart:math' as math;

import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';

/// A figure with its icon. `text` turns the counted value into words.
typedef Stat = ({
  IconData icon,
  AppAccent accent,
  String label,
  int value,
  String Function(int value)? text,
});

/// The figures at the top of a home page, two in a row; one when the text is
/// large.
class StatTiles extends StatelessWidget {
  const new(this.stats, {super.key});

  final List<Stat> stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.textScalerOf(context).scale(10) > 15;
    return LayoutBuilder(
      builder: (context, box) => Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final (i, s) in stats.indexed)
            SizedBox(
              width: wide ? box.maxWidth : (box.maxWidth - 12) / 2,
              child: Entrance(
                index: i,
                child: Card(
                  margin: EdgeInsets.zero,
                  child: MergeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        spacing: 12,
                        children: [
                          IconBadge(s.icon, s.accent, size: 40),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: CountUp(
                                    s.value,
                                    text: s.text ?? (v) => '$v',
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(s.label, style: theme.textTheme.bodySmall),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A share of a whole as a ring that fills; [label] says it in words.
class RateRing extends StatelessWidget {
  const new({
    required this.percent,
    required this.label,
    this.accent = AppAccent.green,
    this.size = 104,
    super.key,
  });

  /// 0 to 100.
  final double percent;
  final String label;
  final AppAccent accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget ring(double t) => CustomPaint(
      size: Size.square(size),
      painter: _RingPainter(percent.clamp(0, 100) / 100 * t, accent),
      child: SizedBox.square(
        dimension: size,
        child: Padding(
          padding: EdgeInsets.all(size * .2),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(color: accent.ink, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
    );
    if (stillMotion(context)) return ring(1);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) => ring(t),
    );
  }
}

class _RingPainter extends CustomPainter {
  const new(this.part, this.accent);

  final double part;
  final AppAccent accent;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.shortestSide * .11;
    final rect = (Offset.zero & size).deflate(width / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = accent.soft;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint);
    if (part > 0) {
      paint.color = accent.bright;
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * part, false, paint);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.part != part || old.accent != accent;
}
