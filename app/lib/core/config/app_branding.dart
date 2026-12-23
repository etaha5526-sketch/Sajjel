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
}
