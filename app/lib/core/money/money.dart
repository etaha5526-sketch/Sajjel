import 'package:intl/intl.dart';

/// An amount of EGP in integer piasters (1 EGP = 100 piasters).
///
/// Money is NEVER a `double` (CLAUDE.md §3, §9). Negative values are allowed
/// only for reversing entries (voids/refunds).
extension type const Money._(int piasters) {
  const new fromPiasters(int piasters) : this._(piasters);

  const new fromPounds(int pounds) : this._(pounds * 100);

  static const Money zero = Money._(0);

  /// Parses user input like `150`, `150.5`, `150.50`, `1,250.75`.
  /// Returns null for invalid input, negatives or more than 2 decimals.
  static Money? tryParse(String input) {
    final text = input.trim().replaceAll(',', '');
    final match = RegExp(r'^(\d{1,12})(?:\.(\d{1,2}))?$').firstMatch(text);
    if (match == null) return null;
    final pounds = int.parse(match.group(1)!);
    final fraction = (match.group(2) ?? '').padRight(2, '0');
    return Money._(pounds * 100 + int.parse(fraction));
  }

  Money operator +(Money other) => Money._(piasters + other.piasters);
  Money operator -(Money other) => Money._(piasters - other.piasters);
  Money operator -() => Money._(-piasters);
  Money times(int count) => Money._(piasters * count);

  bool get isNegative => piasters < 0;
  bool get isZero => piasters == 0;

  /// `150` or `150.50`: what [tryParse] reads back, for editing.
  String get inputText => piasters % 100 == 0
      ? '${piasters ~/ 100}'
      : '${piasters ~/ 100}.${(piasters % 100).toString().padLeft(2, '0')}';

  /// Splits this amount by percentages given in basis points (10000 = 100%).
  ///
  /// The parts always sum exactly to this amount: the remainder after
  /// truncation is distributed one piaster at a time to the first parts.
  List<Money> allocateByBasisPoints(List<int> basisPoints) {
    final total = basisPoints.fold<int>(0, (a, b) => a + b);
    if (total != 10000 || basisPoints.any((b) => b < 0)) {
      throw ArgumentError.value(basisPoints, 'basisPoints', 'must total 10000');
    }
    final sign = piasters.isNegative ? -1 : 1;
    final absolute = piasters.abs();
    final parts = [for (final b in basisPoints) absolute * b ~/ 10000];
    var remainder = absolute - parts.fold<int>(0, (a, b) => a + b);
    for (var i = 0; remainder > 0; i = (i + 1) % parts.length) {
      if (basisPoints[i] == 0) continue;
      parts[i]++;
      remainder--;
    }
    return [for (final p in parts) Money._(p * sign)];
  }

  /// Formats for display, e.g. `1,250.50 ج.م`. Formatting happens only at
  /// the UI edge. Western digits by default (CLAUDE.md §11).
  String format({String locale = 'ar', bool easternArabicDigits = false}) {
    final absolute = piasters.abs();
    final pounds = NumberFormat.decimalPattern('en').format(absolute ~/ 100);
    final fraction = (absolute % 100).toString().padLeft(2, '0');
    final sign = isNegative ? '-' : '';
    final currency = locale == 'en' ? 'EGP' : 'ج.م';
    final number = '$sign$pounds.$fraction';
    final digits = easternArabicDigits ? toEasternArabicDigits(number) : number;
    return locale == 'en' ? '$currency $digits' : '$digits $currency';
  }
}

String toEasternArabicDigits(String input) {
  const eastern = ['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];
  return input.replaceAllMapped(
    RegExp('[0-9]'),
    (m) => eastern[int.parse(m[0]!)],
  );
}
