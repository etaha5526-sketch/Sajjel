import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/logging/app_log.dart';
import 'package:centers_app/core/offline/json_cache.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// The encrypted database on the phone (ADR-0030): server answers for working
/// without internet, and what waits to be sent.
///
/// Every row belongs to one user. Answers go when he signs out; what waits to
/// be sent stays, still encrypted, until he signs in on this phone again.
class LocalStore implements JsonCache {
  new(this.db, this._userId);

  final Database db;
  final String? Function() _userId;

  String? get userId => _userId();

  static const _keyName = 'offline.key';
  static const _fileName = 'offline.db';

  /// Opens the store, or null when this phone cannot keep it safely: then the
  /// app works with internet only.
  static Future<LocalStore?> open(
    String? Function() userId, {
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final path = '${dir.path}/$_fileName';
      var key = await storage.read(key: _keyName);
      if (key == null) {
        final random = Random.secure();
        key = [
          for (var i = 0; i < 32; i++)
            random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ].join();
        // Without its key an old file is unreadable.
        _delete(path);
        await storage.write(key: _keyName, value: key);
      }
      return LocalStore(openDatabase(path, key), userId);
    } on Object catch (e, stack) {
      AppLog.error(e, stack);
      AppLog.warning(LogEvent.offlineStore, code: 'open_failed');
      return null;
    }
  }

  /// [key] is 64 hex digits.
  static Database openDatabase(String path, String key) {
    try {
      return _open(path, key);
    } on SqliteException catch (e) {
      // 26: not a database, or another key. Nobody can read it any more.
      if (e.resultCode != 26) rethrow;
      AppLog.warning(LogEvent.offlineStore, code: 'unreadable');
      _delete(path);
      return _open(path, key);
    }
  }

  static Database _open(String path, String key) {
    final db = sqlite3.open(path);
    try {
      // Plain SQLite answers nothing here and would write plain text.
      final cipher = db.select("pragma cipher = 'sqlcipher'");
      if (cipher.isEmpty || cipher.first.values.first != 'sqlcipher') {
        throw StateError('no encryption');
      }
      db
        ..execute('pragma legacy = 4')
        ..execute("pragma key = \"x'$key'\"")
        // The background task may have it open too.
        ..execute('pragma busy_timeout = 3000')
        ..execute('pragma journal_mode = wal')
        ..execute('pragma synchronous = full');
      _migrate(db);
      return db;
    } on Object {
      db.close();
      rethrow;
    }
  }

  static void _delete(String path) {
    for (final suffix in const ['', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }

  static void _migrate(Database db) {
    if (db.userVersion >= 1) return;
    db.execute('''
begin immediate;
create table if not exists answers (
  user_id text not null,
  key text not null,
  value text not null,
  primary key (user_id, key)
);
create table if not exists attendance_events (
  id text primary key,
  user_id text not null,
  center_id text not null,
  session_id text not null,
  session_title text not null,
  student_id text not null,
  student_number integer not null,
  student_name text not null,
  method text not null,
  cash_piasters integer,
  recorded_at text not null,
  maybe_sent integer not null,
  problem text,
  cash_left_piasters integer
);
create index if not exists attendance_events_user
  on attendance_events (user_id, recorded_at);
pragma user_version = 1;
commit;
''');
  }

  @override
  Json? read(String key) {
    final rows = db.select(
      'select value from answers where user_id = ? and key = ?',
      [userId, key],
    );
    return rows.isEmpty
        ? null
        : jsonDecode(rows.first['value'] as String) as Json;
  }

  @override
  void write(String key, Json value) {
    final user = userId;
    if (user == null) return;
    db.execute('insert or replace into answers values (?, ?, ?)', [
      user,
      key,
      jsonEncode(value),
    ]);
  }

  void delete(String key) => db.execute(
    'delete from answers where user_id = ? and key = ?',
    [userId, key],
  );

  /// Keys of the user's answers starting with [prefix].
  List<String> keys(String prefix) => [
    for (final r in db.select(
      'select key from answers where user_id = ? and substr(key, 1, ?) = ?',
      [userId, prefix.length, prefix],
    ))
      r['key'] as String,
  ];

  /// Keeps no answers of anybody but the signed-in user.
  void forgetOthers() =>
      db.execute('delete from answers where user_id is not ?', [userId]);
}
