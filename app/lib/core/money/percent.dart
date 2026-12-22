/// `1250` basis points → `12.5`.
String percentText(int bp) {
  final whole = bp ~/ 100;
  final rest = (bp % 100).toString().padLeft(2, '0');
  return bp % 100 == 0
      ? '$whole'
      : '$whole.${rest.replaceFirst(RegExp(r'0$'), '')}';
}

/// `12.5` → `1250` basis points; null when not a percentage.
int? parsePercent(String text) {
  final value = text.trim();
  if (value.isEmpty) return 0;
  final m = RegExp(r'^(\d{1,3})(?:\.(\d{1,2}))?$').firstMatch(value);
  if (m == null) return null;
  final bp = int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
  return bp <= 10000 ? bp : null;
}
