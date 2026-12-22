import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:centers_app/app/bootstrap.dart';
import 'package:centers_app/core/config/app_env.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/offline/local_store.dart';
import 'package:centers_app/core/supabase/supabase_gateway.dart';
import 'package:centers_app/features/attendance/data/attendance_sync.dart';
import 'package:centers_app/features/attendance/data/local_records.dart';
import 'package:centers_app/features/attendance/data/supabase_attendance_repository.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

/// Sends waiting attendance when the internet comes back, also after the app
/// was closed. The system starts it; it retries with growing pauses.
abstract final class BackgroundSync {
  static const _task = 'attendance-sync';
  static const _portName = 'attendance-sync';

  /// Lets the system's task reach the running app, which then syncs itself:
  /// two sessions refreshing one token would get in each other's way.
  static void start(Future<bool> Function() sync) {
    final port = ReceivePort()
      ..listen((message) async {
        final app = message as SendPort..send(null);
        final done = await sync();
        app.send(done);
      });
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    Workmanager().initialize(runBackgroundSync).catchError(_report).ignore();
  }

  static void schedule() => Workmanager()
      .registerOneOffTask(
        _task,
        _task,
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingWorkPolicy.keep,
        backoffPolicy: BackoffPolicy.exponential,
        backoffPolicyDelay: const Duration(seconds: 30),
      )
      .catchError(_report)
      .ignore();

  static void _report(Object e, StackTrace stack) => AppLog.error(e, stack);

  /// False asks the system to try again later.
  static Future<bool> run() async =>
      await _askRunningApp() ?? await _syncAlone();

  /// Null when the app is not running.
  static Future<bool?> _askRunningApp() async {
    final app = IsolateNameServer.lookupPortByName(_portName);
    if (app == null) return null;
    final port = ReceivePort();
    try {
      app.send(port.sendPort);
      final answers = StreamIterator(port);
      // The name may outlive the app: then nobody answers.
      final alive = await answers.moveNext().timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      );
      if (!alive) return null;
      await answers.moveNext().timeout(const Duration(minutes: 3));
      return answers.current as bool;
    } on TimeoutException {
      return false;
    } finally {
      port.close();
    }
  }

  static Future<bool> _syncAlone() async {
    final env = AppEnv.fromDefines();
    if (env.validate().isNotEmpty) return true;
    final client = await connect(env);
    final store = await LocalStore.open(() => client.auth.currentUser?.id);
    if (store == null) return false;
    try {
      // Signed out: the records wait for their user.
      if (store.userId == null) return true;
      final server = SupabaseAttendanceRepository(SupabaseGateway(client));
      final failure = await AttendanceSync(
        LocalRecords(store),
        server.sync,
      ).run();
      return failure == null;
    } finally {
      store.db.close();
    }
  }
}

/// Entry point of the system's task.
@pragma('vm:entry-point')
void runBackgroundSync() => Workmanager().executeTask((_, _) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    return await BackgroundSync.run();
  } on Object catch (e, stack) {
    AppLog.error(e, stack);
    return false;
  }
});
