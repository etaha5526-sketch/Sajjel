import 'package:centers_app/core/theme/app_accents.dart';
import 'package:material_ui/material_ui.dart';

/// The icon of a section: white on its color, with a little depth.
class IconBadge extends StatelessWidget {
  const new(this.icon, this.accent, {this.size = 44, super.key});

  final IconData icon;
  final AppAccent accent;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent.bright, accent.ink],
        ),
        borderRadius: BorderRadius.circular(size * .32),
        boxShadow: [
          BoxShadow(
            color: accent.ink.withValues(alpha: .28),
            blurRadius: size * .2,
            offset: Offset(0, size * .08),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // A soft light in the corner.
          PositionedDirectional(
            top: -size * .3,
            end: -size * .25,
            child: Container(
              width: size * .8,
              height: size * .8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: .14),
              ),
            ),
          ),
          Icon(icon, color: Colors.white, size: size * .54),
        ],
      ),
    ),
  );
}

/// The first letter of a person's name, always in the same color for the
/// same name.
class PersonBadge extends StatelessWidget {
  const new(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    final text = name.trim();
    final sum = text.codeUnits.fold(0, (s, c) => s + c);
    final accent = AppAccent.values[sum % AppAccent.values.length];
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: 22,
        backgroundColor: accent.soft,
        child: Text(
          text.isEmpty ? '' : text.characters.first,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: accent.ink,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
