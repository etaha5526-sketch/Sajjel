import 'package:material_ui/material_ui.dart';

/// Brand color tokens (CLAUDE.md §0). Change brand colors here only.
abstract final class AppColors {
  static const Color primary = Color(0xFF1B3A8A);
  static const Color accent = Color(0xFFF59E0B);
  static const Color neutral = Color(0xFF475569);
  static const Color white = Color(0xFFFFFFFF);

  /// Text/icons on top of [accent]. Amber is light, so content must be dark.
  static const Color onAccent = Color(0xFF1F2937);
  static const Color surface = Color(0xFFF8FAFC);
  static const Color onSurface = Color(0xFF0F172A);
  static const Color error = Color(0xFFB91C1C);
  static const Color success = Color(0xFF15803D);

  /// Second line of a chart, next to [primary]. Checked for color blindness.
  static const Color chartSecond = Color(0xFFB45309);
}
