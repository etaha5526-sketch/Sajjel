import 'dart:async';
import 'dart:io';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/function_error_mapper.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Server calls shared by the repositories: one timeout, typed failures,
/// never an exception.
class SupabaseGateway {
  const new(this.client);

  final SupabaseClient client;

  static const timeout = Duration(seconds: 15);

  /// Calls an Edge Function and returns its JSON object.
  Future<Result<Map<String, Object?>>> invoke(
    String fn,
    Map<String, Object?> body,
  ) async {
    try {
      final res = await client.functions
          .invoke(fn, body: body)
          .timeout(timeout);
      final data = res.data;
      return Ok(
        data is Map<String, Object?> ? data : const <String, Object?>{},
      );
    } on FunctionException catch (e) {
      return Err(mapFunctionError(e.status, e.details));
    } on Object catch (e) {
      return Err(mapException(e));
    }
  }

  /// Returns the temporary password, shown once. The server decides who may
  /// reset whom.
  Future<Result<String>> resetPassword(String userId) async {
    final res = await invoke('account-reset-password', {'user_id': userId});
    return switch (res) {
      Err(:final failure) => Err(failure),
      Ok(:final value) => Ok(value['temporary_password']! as String),
    };
  }

  /// Calls a database function and converts its answer with [parse].
  Future<Result<T>> rpc<T>(
    String fn, {
    required T Function(Object? data) parse,
    Map<String, Object?> params = const {},
  }) => guard(() async => parse(await client.rpc<Object?>(fn, params: params)));

  Future<Result<T>> guard<T>(Future<T> Function() run) async {
    try {
      return Ok(await run().timeout(timeout));
    } on Object catch (e) {
      return Err(mapException(e));
    }
  }

  static Failure mapException(Object e) => switch (e) {
    SocketException() || TimeoutException() => const NetworkFailure(),
    AuthRetryableFetchException() => const NetworkFailure(),
    AuthApiException(code: 'mfa_verification_failed') =>
      const InvalidCredentialsFailure(),
    AuthException(statusCode: '429') => const RateLimitedFailure(),
    AuthException() => const UnauthorizedFailure(),
    PostgrestException(:final code) => switch (code) {
      'PT403' || '42501' || 'PGRST301' => const UnauthorizedFailure(),
      'PT404' || 'PGRST116' => const NotFoundFailure(),
      'PT409' || '23505' => const ConflictFailure(),
      'PT422' || '23514' => const ValidationFailure(),
      'PT429' => const RateLimitedFailure(),
      _ => const UnexpectedFailure(),
    },
    _ => const UnexpectedFailure(),
  };
}
