import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Everything the app may log. Fixed names on purpose: a log line cannot
/// carry a name, phone, code or token if it has no free text (CLAUDE.md §7).
enum LogEvent { deviceIntegrity, captchaError, offlineStore }

abstract final class AppLog {
  static final _code = RegExp(r'^[a-zA-Z0-9_.-]{1,40}$');

  /// [code] is a short technical code; anything else is dropped.
  static void warning(LogEvent event, {String? code}) {
    final safe = code != null && _code.hasMatch(code) ? code : null;
    if (kDebugMode) {
      developer.log('${event.name} ${safe ?? ''}', name: 'app');
    }
    if (!Sentry.isEnabled) return;
    Sentry.captureMessage(
      safe == null ? event.name : '${event.name}: $safe',
      level: SentryLevel.warning,
    ).ignore();
  }

  /// Only the type and the stack trace leave the device (see [scrub]).
  static void error(Object error, StackTrace stack) {
    if (kDebugMode) {
      developer.log('error', name: 'app', error: error, stackTrace: stack);
    }
    if (!Sentry.isEnabled) return;
    Sentry.captureException(error, stackTrace: stack).ignore();
  }

  /// Runs the app under Sentry, or directly when no DSN is configured.
  static Future<void> run({
    required String dsn,
    required String environment,
    required Future<void> Function() app,
  }) async {
    if (dsn.isEmpty) return await app();
    await SentryFlutter.init((options) {
      options
        ..dsn = dsn
        ..environment = environment
        ..sendDefaultPii = false
        ..attachScreenshot = false
        ..attachViewHierarchy = false
        ..maxBreadcrumbs = 0
        ..enableAutoSessionTracking = false
        ..beforeSend = (event, _) => scrub(event);
    }, appRunner: app);
  }

  /// Exception messages can quote user input or database rows, so they are
  /// removed; type, code location and app version stay.
  static SentryEvent scrub(SentryEvent event) {
    event
      ..user = null
      ..request = null
      ..serverName = null
      ..breadcrumbs = null;
    event.contexts.device?.name = null;
    for (final e in event.exceptions ?? const <SentryException>[]) {
      e.value = null;
    }
    return event;
  }
}
