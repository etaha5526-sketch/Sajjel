import 'dart:convert';

import 'package:centers_app/features/auth/domain/app_role.dart';

/// Who is signed in, as told by the access token claims set by the Custom
/// Access Token Hook. Claims are only hints for routing: the database
/// re-checks every permission (ADR-0013).
sealed class AuthStatus {
  const new();
}

final class SignedOut extends AuthStatus {
  const new();
}

final class SignedIn extends AuthStatus {
  const new({
    required this.userId,
    required this.role,
    required this.mustChangePassword,
    required this.aal2,
    this.centerId,
  });

  /// Reads the claims from a JWT access token. Returns null if the token is
  /// malformed or has no known role (for example an account row is missing).
  static SignedIn? fromAccessToken(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final claims = jsonDecode(payload);
      if (claims is! Map<String, Object?>) return null;
      final role = AppRole.tryParse(claims['app_role'] as String?);
      final sub = claims['sub'];
      if (role == null || sub is! String) return null;
      return SignedIn(
        userId: sub,
        role: role,
        mustChangePassword: claims['must_change_password'] == true,
        aal2: claims['aal'] == 'aal2',
        centerId: claims['center_id'] as String?,
      );
    } on FormatException {
      return null;
    }
  }

  final String userId;
  final AppRole role;
  final bool mustChangePassword;

  /// True after a TOTP verification in this session (required for admins).
  final bool aal2;
  final String? centerId;
}
