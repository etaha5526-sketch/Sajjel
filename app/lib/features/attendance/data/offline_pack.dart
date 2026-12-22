import 'dart:convert';

import 'package:centers_app/core/json.dart';
import 'package:centers_app/features/attendance/domain/attendance_models.dart';
import 'package:crypto/crypto.dart';

/// What `offline_pack` returned for one center: the sessions of these days and
/// the students of their subjects.
final class OfflinePack {
  new(this.centerId, this.json)
    : sessions = {
        for (final s in jsonList(json['sessions'], (s) => s))
          s['session_id']! as String: s,
      },
      _subjects = {
        for (final s in jsonList(json['subjects'], (s) => s))
          s['subject_id']! as String: s,
      };

  final String centerId;
  final Json json;
  final Map<String, Json> sessions;
  final Map<String, Json> _subjects;

  DateTime get at => DateTime.parse(json['at']! as String);

  /// The last day it covers is the one after [today].
  String get today => json['today']! as String;

  int get endingSessions => json['ending_sessions']! as int;
  int get endingDays => json['ending_days']! as int;

  List<Json> students(Json session) =>
      jsonList(_subjects[session['subject_id']]?['students'], (s) => s);

  /// Price of one session; null for a teacher, or when there is none.
  int? price(Json session) =>
      _subjects[session['subject_id']]?['price_piasters'] as int?;

  Json? find(Json session, RecordTarget target) {
    final (String key, Object value) = switch (target) {
      ByCard(:final code) => ('card', cardHash(code)),
      ByNumber(:final number) => ('student_number', number),
      ById(:final id) => ('student_id', id),
    };
    return students(session).where((s) => s[key] == value).firstOrNull;
  }

  /// Student id → `{status, at}`, as the server knew it.
  Json marks(Json session) => session['marks']! as Json;

  /// The server told us meanwhile that he is recorded.
  void mark(String sessionId, String studentId, DateTime at) {
    final session = sessions[sessionId];
    if (session == null) return;
    marks(session)[studentId] = <String, Object?>{
      'status': AttendanceStatus.present.name,
      'at': at.toUtc().toIso8601String(),
    };
  }

  /// Cards are kept as hashes only.
  static String cardHash(String code) =>
      sha256.convert(utf8.encode(code.trim())).toString().substring(0, 32);
}
