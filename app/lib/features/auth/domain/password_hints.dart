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
