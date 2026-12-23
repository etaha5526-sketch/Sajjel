import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:material_ui/material_ui.dart';

/// Small, short movements (docs/BRAND.md). Every one of them is skipped when
/// the phone asks for less motion, and none of them delays a tap.
bool stillMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Fades and rises into place once. [index] makes a list arrive in order.
class Entrance extends StatelessWidget {
  const new({required this.child, this.index = 0, super.key});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (stillMotion(context)) return child;
    final wait = index.clamp(0, 8) * 45;
    final total = wait + 260;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(wait / total, 1, curve: Curves.easeOutCubic),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Counts up to [value]. Screen readers hear the final text only.
class CountUp extends StatelessWidget {
  const new(this.value, {required this.text, this.style, super.key});

  final int value;
  final String Function(int value) text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => stillMotion(context)
      ? Text(text(value), style: style)
      : TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
          builder: (context, t, _) => Text(
            text((value * t).round()),
            semanticsLabel: text(value),
            style: style,
          ),
        );
}

/// Gives way a little under the finger.
class PressScale extends StatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _down = false;

  void _set({required bool down}) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _set(down: true),
    onPointerUp: (_) => _set(down: false),
    onPointerCancel: (_) => _set(down: false),
    child: AnimatedScale(
      scale: _down && !stillMotion(context) ? .96 : 1,
      duration: const Duration(milliseconds: 110),
      child: widget.child,
    ),
  );
}

/// Grey rows in the shape of what is coming.
class Skeleton extends StatefulWidget {
  const new({this.rows = 5, super.key});

  final int rows;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    lowerBound: .45,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (stillMotion(context)) {
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true).ignore();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outlineVariant;
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
    );
    return Semantics(
      label: AppLocalizations.of(context).loading,
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: FadeTransition(
          opacity: _pulse,
          child: Column(
            spacing: 20,
            children: [
              for (var i = 0; i < widget.rows; i++)
                Row(
                  spacing: 16,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [bar(i.isEven ? 180 : 140, 14), bar(100, 10)],
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
