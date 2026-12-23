/// The ONLY place the product name lives (CLAUDE.md §0). The name is temporary.
///
/// Native display names are set separately per flavor in
/// `android/app/build.gradle.kts` (and iOS xcconfigs later). See docs/RENAME.md.
abstract final class AppBranding {
  static const String nameAr = 'سجّل';
  static const String nameEn = 'Sajjel';
  static const String taglineAr = 'إدارة السنتر من موبايلك';
  static const String taglineEn = 'Run your center from your phone';

  /// The name drawn as a logo. The images change with the name.
  static String logoFor(String languageCode) =>
      'assets/brand/logo_${languageCode == 'en' ? 'en' : 'ar'}.png';

  /// Name for the given language code; Arabic is the default.
  static String nameFor(String languageCode) =>
      languageCode == 'en' ? nameEn : nameAr;

  static String taglineFor(String languageCode) =>
      languageCode == 'en' ? taglineEn : taglineAr;

  /// The symbol alone, in gold, for printed cards (docs/brand/mark-gold.svg).
  static const String markSvg =
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-38.0 -359.6 494.6 '
      '397.6"><path fill="#E3C27E" d="M38,-118 L38,-60 Q38,-50.887 '
      '44.444,-44.444 Q50.887,-38 60,-38 Q69.113,-38 75.556,-44.444 '
      'Q82,-50.887 82,-60 L82,-98 L158,-98 L158,-60 Q158,-50.314 '
      '162.223,-45.947 Q166.181,-41.854 174.065,-41.058 Q184.452,-40.01 '
      '194.817,-45.253 Q206.334,-51.078 212.939,-62.734 Q213.181,-63.162 '
      '213.435,-63.583 L391.435,-359.583 L456.565,-320.417 L278.797,-24.803 '
      'Q260.898,6.491 229.121,22.565 Q198.928,37.837 166.435,34.558 '
      'Q139.705,31.861 119.907,17.578 Q109.94,25.299 98.158,30.283 '
      'Q79.913,38 60,38 Q40.087,38 21.842,30.283 Q4.249,22.842 -9.296,9.296 '
      'Q-22.842,-4.249 -30.283,-21.842 Q-38,-40.087 -38,-60 L-38,-118 '
      'Z"/></svg>';
}
