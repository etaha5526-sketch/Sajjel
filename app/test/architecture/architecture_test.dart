import 'dart:io';

import 'package:centers_app/core/config/app_branding.dart';
import 'package:flutter_test/flutter_test.dart';

/// Static guards over `lib/`. They protect rules that types cannot.
void main() {
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => !f.path.contains('/l10n/gen/'))
      .toList();

  String rel(File f) => f.path.replaceAll(r'\', '/');

  test('lib/ contains Dart files', () => expect(files, isNotEmpty));

  test('admin code is imported only by admin files (ADR-0004)', () {
    final offenders = [
      for (final f in files)
        if (!rel(f).startsWith('lib/features/admin/') &&
            rel(f) != 'lib/main_admin.dart' &&
            _imports(f).any((i) => i.contains('features/admin/')))
          rel(f),
    ];
    expect(offenders, isEmpty);
  });

  test('product name appears only in AppBranding (CLAUDE.md §0)', () {
    final names = [AppBranding.nameAr, AppBranding.nameEn];
    final offenders = [
      for (final f in files)
        if (rel(f) != 'lib/core/config/app_branding.dart' &&
            names.any(f.readAsStringSync().contains))
          rel(f),
    ];
    expect(offenders, isEmpty);
  });

  test('ARB files do not hard-code the product name', () {
    final names = [AppBranding.nameAr, AppBranding.nameEn];
    for (final arb in ['lib/l10n/app_ar.arb', 'lib/l10n/app_en.arb']) {
      final text = File(arb).readAsStringSync();
      expect(names.any(text.contains), isFalse, reason: arb);
    }
  });

  test('native display names match AppBranding (docs/RENAME.md)', () {
    final public = File('android/app/src/public/res/values/strings.xml')
        .readAsStringSync();
    final admin = File('android/app/src/admin/res/values/strings.xml')
        .readAsStringSync();
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(public, contains('>${AppBranding.nameAr}</string>'));
    expect(admin, contains('>${AppBranding.nameAr} - '));
    expect(plist, contains('<string>${AppBranding.nameAr}</string>'));
  });

  test('no deprecated package:flutter/material.dart imports', () {
    final offenders = [
      for (final f in files)
        if (f.readAsStringSync().contains("'package:flutter/material.dart'"))
          rel(f),
    ];
    expect(offenders, isEmpty);
  });

  test('money code never uses double (CLAUDE.md §9)', () {
    final code = _codeWithoutComments(File('lib/core/money/money.dart'));
    expect(RegExp(r'\bdouble\b').hasMatch(code), isFalse);
  });

  test('UI and domain layers never import Supabase directly', () {
    final offenders = [
      for (final f in files)
        if ((rel(f).contains('/presentation/') ||
                rel(f).contains('/domain/')) &&
            f.readAsStringSync().contains('package:supabase'))
          rel(f),
    ];
    expect(offenders, isEmpty);
  });
}

/// Import/export directives of a Dart file.
Iterable<String> _imports(File f) => f
    .readAsLinesSync()
    .map((l) => l.trim())
    .where((l) => l.startsWith('import ') || l.startsWith('export '));

/// Source with line comments and doc comments removed.
String _codeWithoutComments(File f) => f
    .readAsLinesSync()
    .map((l) => l.replaceFirst(RegExp('//.*'), ''))
    .join('\n');
