/// Phone numbers as the server accepts them: digits with an optional plus.
abstract final class Phone {
  static final _valid = RegExp(r'^\+?[0-9]{8,15}$');
  static final _separators = RegExp(r'[\s\-().\u200e\u200f\u202a-\u202e]');

  /// Spreadsheets drop the first zero of 01xxxxxxxxx.
  static final _lostZero = RegExp(r'^1[0125][0-9]{8}$');

  static const _eastern = '٠١٢٣٤٥٦٧٨٩';

  /// Null when [input] is not a phone number.
  static String? tryParse(String input) {
    final digits = westernDigits(input).replaceAll(_separators, '');
    if (_lostZero.hasMatch(digits)) return '0$digits';
    return _valid.hasMatch(digits) ? digits : null;
  }

  static String westernDigits(String text) => text.replaceAllMapped(
    RegExp('[$_eastern]'),
    (m) => '${_eastern.indexOf(m[0]!)}',
  );
}
