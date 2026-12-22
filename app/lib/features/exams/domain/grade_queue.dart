import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/domain/exam_repository.dart';
import 'package:flutter/foundation.dart';

typedef RefusedGrade = ({GradeEntry entry, Failure failure});

/// Saves typed grades in the background, several at a time, so typing never
/// waits for the internet. Nothing is dropped silently: without internet it
/// tries again, and a grade the server refuses lands in [refused].
class GradeQueue extends ChangeNotifier {
  new(this._send, {this.wait = const Duration(seconds: 1)});

  final Future<Result<void>> Function(List<GradeEntry> grades) _send;

  /// Collects what is typed meanwhile into one request.
  final Duration wait;
  static const retryAfter = Duration(seconds: 5);

  final _waiting = <String, GradeEntry>{};
  var _sending = <String, GradeEntry>{};
  final _entered = <String, GradeEntry>{};
  final refused = <RefusedGrade>[];
  Failure? _failure;
  Timer? _timer;
  Future<void>? _running;
  bool _oneByOne = false;
  bool _disposed = false;

  /// Why the last try failed; null while all goes well.
  Failure? get failure => _failure;

  /// How many are not on the server yet.
  int get unsaved => {..._waiting.keys, ..._sending.keys}.length;

  /// What was entered here for this student, saved or on its way.
  GradeEntry? entry(String studentId) => _entered[studentId];

  void add(GradeEntry entry) {
    _waiting[entry.studentId] = entry;
    _entered[entry.studentId] = entry;
    refused.removeWhere((r) => r.entry.studentId == entry.studentId);
    _failure = null;
    _schedule(wait);
    notifyListeners();
  }

  /// The sheet was loaded again and holds everything saved so far.
  void forgetSaved() {
    _entered.removeWhere(
      (id, _) => !_waiting.containsKey(id) && !_sending.containsKey(id),
    );
    notifyListeners();
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(flush()));
  }

  /// Sends everything now. Completes when all is saved or a try failed.
  Future<void> flush() => _running ??= _run().whenComplete(() {
    _running = null;
    if (!_disposed) notifyListeners();
  });

  Future<void> _run() async {
    _timer?.cancel();
    while (_waiting.isNotEmpty) {
      _sending = Map.fromEntries(
        _waiting.entries.take(_oneByOne ? 1 : ExamRepository.batchSize),
      );
      _sending.keys.forEach(_waiting.remove);
      _failure = null;
      if (!_disposed) notifyListeners();
      final result = await _send(_sending.values.toList());
      final sent = _sending;
      _sending = {};
      if (result case Err(:final failure)) {
        final refusedByServer =
            failure is NotFoundFailure ||
            failure is ValidationFailure ||
            failure is ConflictFailure;
        if (refusedByServer && sent.length == 1) {
          final entry = sent.values.single;
          // Unless he typed something newer for the same student meanwhile.
          if (!_waiting.containsKey(entry.studentId)) {
            _entered.remove(entry.studentId);
            refused.add((entry: entry, failure: failure));
          }
          continue;
        }
        for (final e in sent.entries) {
          _waiting.putIfAbsent(e.key, () => e.value);
        }
        if (refusedByServer) {
          // One bad grade refuses the whole batch: find it.
          _oneByOne = true;
          continue;
        }
        _failure = failure;
        if (failure is NetworkFailure && !_disposed) _schedule(retryAfter);
        return;
      }
    }
    _oneByOne = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
