import 'package:material_ui/material_ui.dart';

/// One color per part of the app, so a section is known by its color as well
/// as by its icon and name (docs/BRAND.md). Never the only sign of anything.
enum AppAccent {
  /// Attendance and the center itself.
  green(Color(0xFF0E7F66), Color(0xFF14A383), Color(0xFFECF8F5)),

  /// Money.
  gold(Color(0xFF8F5F0B), Color(0xFFD39A32), Color(0xFFF8ECD3)),

  /// Subjects, exams.
  blue(Color(0xFF1F5FA8), Color(0xFF4A8FDC), Color(0xFFE0EBF8)),

  /// People.
  violet(Color(0xFF5B479E), Color(0xFF8A74D1), Color(0xFFEAE5F7)),

  /// Messages and what needs a look.
  coral(Color(0xFFA9432C), Color(0xFFE0775C), Color(0xFFFBE6E0));

  new(this.ink, this.bright, this.soft);

  /// Text and icons on white or on [soft].
  final Color ink;

  /// The light end of the badge.
  final Color bright;
  final Color soft;
}
