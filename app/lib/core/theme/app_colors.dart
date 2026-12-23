import 'package:material_ui/material_ui.dart';

/// Brand color tokens (docs/BRAND.md). Change brand colors here only; the
/// native icons and launch screens have their own copy, listed there.
abstract final class AppColors {
  static const Color primary = Color(0xFF0B3D33);

  /// The lower end of the green top of a home page.
  static const Color primaryBright = Color(0xFF12594A);
  static const Color accent = Color(0xFFE3C27E);
  static const Color neutral = Color(0xFF4A5B56);
  static const Color white = Color(0xFFFFFFFF);

  /// Text/icons on top of [accent]. Gold is light, so content must be dark.
  static const Color onAccent = Color(0xFF10201C);
  static const Color surface = Color(0xFFF3F6F3);

  /// Edges of cards, and the background of what is selected.
  static const Color line = Color(0xFFCFDAD4);
  static const Color tint = Color(0xFFDCE9E3);
  static const Color onSurface = Color(0xFF10201C);
  static const Color error = Color(0xFFB3261E);
  static const Color success = Color(0xFF1B7F4B);

  /// White text on top of these two.
  static const Color warning = Color(0xFF8A5200);
  static const Color info = Color(0xFF1F5FA8);

  /// The two lines of a chart. Checked together for color blindness.
  static const Color chartFirst = Color(0xFF0E7F66);
  static const Color chartSecond = Color(0xFFC8811A);
}
