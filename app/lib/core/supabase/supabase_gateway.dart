import 'dart:async';
import 'dart:io';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/error/function_error_mapper.dart';
import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/offline/json_cache.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Server calls shared by the repositories: one timeout, typed failures,
/// never an exception.
class SupabaseGateway {
  const new(this.client, {this.cache});

  final SupabaseClient client;

  /// Answers kept for working without internet; null keeps nothing.
  final JsonCache? cache;

  static const timeout = Duration(seconds: 15);

  /// How long to wait when an answer kept on the phone can be used instead.
  static const cachedTimeout = Duration(seconds: 4);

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

  /// Like [guard], but keeps the last answer under [key] and returns it when
  /// there is no internet.
  Future<Result<T>> cached<T>(
    String key,
    Future<Json> Function() fetch,
    T Function(Json json) parse,
  ) async {
    final old = cache?.read(key);
    final fresh = await guard(
      () => old == null ? fetch() : fetch().timeout(cachedTimeout),
    );
    switch (fresh) {
      case Ok(:final value):
        cache?.write(key, value);
        return Ok(parse(value));
      case Err(failure: NetworkFailure()) when old != null:
        return Ok(parse(old));
      case Err(:final failure):
        return Err(failure);
    }
  }

  /// What the phone kept under [key] at once, then the fresh answer. Without
  /// internet the kept one stays; it carries when it was saved ([savedAt]).
  /// A kept answer that does not [fits] is not used.
  Stream<Result<T>> live<T>(
    String key,
    Future<Json> Function() fetch,
    T Function(Json json) parse, {
    bool Function(Json kept)? fits,
  }) async* {
    var old = cache?.read(key);
    if (old != null && fits != null && !fits(old)) old = null;
    if (old != null) yield Ok(parse(old));
    final fresh = await guard(fetch);
    switch (fresh) {
      case Ok(:final value):
        cache?.write(key, {
          ...value,
          savedAtKey: DateTime.now().toUtc().toIso8601String(),
        });
        yield Ok(parse(value));
      case Err(:final failure):
        if (old == null || failure is! NetworkFailure) yield Err(failure);
    }
  }

  /// Linux and Darwin codes of a connection that was never made: network
  /// down, network or host unreachable, refused.
  static const _neverConnected = {50, 51, 61, 65, 100, 101, 111, 113};

  static Failure mapException(Object e) => switch (e) {
    SocketException(:final message, :final osError) => NetworkFailure(
      notSent:
          message.startsWith('Failed host lookup') ||
          _neverConnected.contains(osError?.errorCode),
    ),
    TimeoutException() || ClientException() => const NetworkFailure(),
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
      // The server or its database cannot be reached just now.
      '502' ||
      '503' ||
      '504' ||
      'PGRST000' ||
      'PGRST001' ||
      'PGRST002' ||
      'PGRST003' => const NetworkFailure(),
      _ => const UnexpectedFailure(),
    },
    _ => const UnexpectedFailure(),
  };
}
