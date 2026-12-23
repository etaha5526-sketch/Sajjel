import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/widgets/icon_badge.dart';
import 'package:centers_app/core/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';

/// One place of the app the user may open.
typedef HubItem = ({
  IconData icon,
  AppAccent accent,
  String label,
  VoidCallback open,
});

/// Places as tiles, two in a row; one when the text is large.
class HubGrid extends StatelessWidget {
  const new(this.items, {super.key});

  final List<HubItem> items;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.textScalerOf(context).scale(10) > 15;
    return LayoutBuilder(
      builder: (context, box) => Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final (i, item) in items.indexed)
            SizedBox(
              width: wide ? box.maxWidth : (box.maxWidth - 12) / 2,
              child: Entrance(
                index: i,
                child: PressScale(
                  child: Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: item.open,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            IconBadge(item.icon, item.accent, size: 48),
                            Text(
                              item.label,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ],
                        ),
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

/// A row of round-the-corner jobs: badge above its name.
class ShortcutRow extends StatelessWidget {
  const new(this.items, {super.key});

  final List<HubItem> items;

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    if (large) return HubGrid(items);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in items)
            Expanded(
              child: PressScale(
                child: InkWell(
                  onTap: item.open,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 14,
                    ),
                    child: Column(
                      spacing: 8,
                      children: [
                        IconBadge(item.icon, item.accent, size: 46),
                        Text(
                          item.label,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ],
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

/// A group of places that opens and closes. Closed, it still says what is in
/// it.
class HubGroup extends StatefulWidget {
  const new({
    required this.icon,
    required this.accent,
    required this.title,
    required this.items,
    this.open = false,
    super.key,
  });

  final IconData icon;
  final AppAccent accent;
  final String title;
  final List<HubItem> items;

  /// Starts open.
  final bool open;

  @override
  State<HubGroup> createState() => _HubGroupState();
}

class _HubGroupState extends State<HubGroup> {
  late bool _open = widget.open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.items.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: widget.open,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        expansionAnimationStyle: stillMotion(context)
            ? AnimationStyle.noAnimation
            : const AnimationStyle(
                duration: Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
              ),
        leading: IconBadge(widget.icon, widget.accent),
        title: Text(widget.title, style: theme.textTheme.titleMedium),
        subtitle: _open
            ? null
            : Text(widget.items.map((i) => i.label).join('، ')),
        onExpansionChanged: (open) => setState(() => _open = open),
        children: [
          for (final item in widget.items)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(item.icon, color: item.accent.ink),
              title: Text(item.label),
              trailing: const Icon(Icons.chevron_right),
              onTap: item.open,
            ),
        ],
      ),
    );
  }
}

/// The green top of a home page: who, where and when.
class HomeHeader extends StatelessWidget {
  const new({
    required this.hello,
    required this.title,
    required this.lines,
    this.child,
    super.key,
  });

  final String hello;
  final String title;
  final List<String> lines;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.primary, AppColors.primaryBright],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        painter: const _Rings(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                hello,
                style: text.titleMedium?.copyWith(color: AppColors.accent),
              ),
              Text(
                title,
                style: text.headlineSmall?.copyWith(
                  color: AppColors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              for (final line in lines)
                Text(
                  line,
                  style: text.bodyMedium?.copyWith(
                    color: AppColors.white.withValues(alpha: .86),
                  ),
                ),
              ?child,
            ],
          ),
        ),
      ),
    );
  }
}

/// Quiet gold rings behind the name.
class _Rings extends CustomPainter {
  const new();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final center = Offset(size.width * .08, size.height * .2);
    for (var i = 1; i <= 4; i++) {
      paint.color = AppColors.accent.withValues(alpha: .26 - i * .05);
      canvas.drawCircle(center, 34.0 * i, paint);
    }
  }

  @override
  bool shouldRepaint(_Rings old) => false;
}
