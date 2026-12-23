import 'dart:math' as math;

import 'package:centers_app/core/theme/app_accents.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  // WCAG AA for normal text: ≥ 4.5:1 (CLAUDE.md §11).
  final scheme = AppTheme.light().colorScheme;
  final pairs = <String, (Color, Color)>{
    'onPrimary/primary': (scheme.onPrimary, scheme.primary),
    'onSecondary/secondary': (scheme.onSecondary, scheme.secondary),
    'onPrimaryContainer/primaryContainer': (
      scheme.onPrimaryContainer,
      scheme.primaryContainer,
    ),
    'onSurface/surface': (scheme.onSurface, scheme.surface),
    'onSurfaceVariant/surface': (scheme.onSurfaceVariant, scheme.surface),
    'primary/surface': (scheme.primary, scheme.surface),
    'onError/error': (scheme.onError, scheme.error),
    'white/success': (AppColors.white, AppColors.success),
    'white/warning': (AppColors.white, AppColors.warning),
    'white/info': (AppColors.white, AppColors.info),
    'neutral/surface': (AppColors.neutral, AppColors.surface),
    'neutral/white': (AppColors.neutral, AppColors.white),
    'white/primaryBright': (AppColors.white, AppColors.primaryBright),
    'accent/primaryBright': (AppColors.accent, AppColors.primaryBright),
    for (final a in AppAccent.values) ...{
      '${a.name}/white': (a.ink, AppColors.white),
      '${a.name}/soft': (a.ink, a.soft),
    },
  };
  for (final MapEntry(key: name, value: (fg, bg)) in pairs.entries) {
    test('contrast $name ≥ 4.5', () {
      expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5));
    });
  }

  test('theme uses brand tokens and the bundled font', () {
    final theme = AppTheme.light();
    expect(theme.colorScheme.primary, AppColors.primary);
    expect(theme.colorScheme.secondary, AppColors.accent);
    expect(theme.textTheme.bodyMedium?.fontFamily, AppTheme.fontFamily);
  });
}
