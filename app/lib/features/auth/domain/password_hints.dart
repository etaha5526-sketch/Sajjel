import 'dart:convert';

/// Client-side password checks. A convenience only: the server enforces the
/// full policy, including the common-password blocklist (CLAUDE.md §6–7).
/// Codes match the server's `weak_password` reasons.
String? passwordProblem(String password, {List<String> identity = const []}) {
  if (password.length < 8) return 'too_short';
  if (utf8.encode(password).length > 72) return 'too_long';
  final lower = password.toLowerCase();
  for (final id in identity) {
    if (id.isNotEmpty && lower == id.trim().toLowerCase()) {
      return 'matches_identity';
    }
  }
  if (password.split('').toSet().length < 3) return 'too_simple';
  return null;
}

enum PasswordStrength { weak, fair, strong }

/// Rough guide while typing. Length counts more than symbols, runs such as
/// "1234" or "aaaa" count once.
PasswordStrength passwordStrength(
  String password, {
  List<String> identity = const [],
}) {
  if (passwordProblem(password, identity: identity) != null) {
    return PasswordStrength.weak;
  }
  final units = password.toLowerCase().codeUnits;
  var useful = 1;
  for (var i = 1; i < units.length; i++) {
    if ((units[i] - units[i - 1]).abs() > 1) useful++;
  }
  final kinds = [
    RegExp('[0-9٠-٩]'),
    RegExp('[a-z]'),
    RegExp('[A-Z]'),
    RegExp('[^0-9٠-٩a-zA-Z]'),
  ].where((r) => r.hasMatch(password)).length;
  final score = useful + 2 * (kinds - 1);
  return switch (score) {
    < 9 => PasswordStrength.weak,
    < 14 => PasswordStrength.fair,
    _ => PasswordStrength.strong,
  };
}
