import 'dart:async';

import 'package:centers_app/core/error/failure.dart';
import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/exams/domain/exam_models.dart';
import 'package:centers_app/features/exams/domain/grade_queue.dart';
import 'package:flutter_test/flutter_test.dart';

GradeEntry _g(int i, [num? score = 10]) =>
    (studentId: 's$i', score: score, remove: false);

void main() {
  test('grades: what counts as one, and how it is written', () {
    expect(parseScore('17.5', 20), 17.5);
    expect(parseScore(' 0 ', 20), 0);
    for (final bad in ['', '21', '-1', '1.234', '1.', 'x', '1e1']) {
      expect(parseScore(bad, 20), isNull, reason: bad);
    }
    expect(
      [scoreText(18), scoreText(18.0), scoreText(17.25)],
      ['18', '18', '17.25'],
    );
  });

  test('ranks: equal grades share a place, absent have none', () {
    GradeRow row(int i, num? score) =>
        GradeRow(id: 's$i', number: i, name: '', entered: true, score: score);
    expect(rankGrades([row(1, 10), row(2, 18), row(3, null), row(4, 18)]), {
      's2': (rank: 1, tied: true),
      's4': (rank: 1, tied: true),
      's1': (rank: 3, tied: false),
    });
  });

  testWidgets('collects what is typed, at most 100 at once', (tester) async {
    final sent = <int>[];
    final queue = GradeQueue((g) async {
      sent.add(g.length);
      return const Ok(null);
    });
    for (var i = 0; i < 230; i++) {
      queue.add(_g(i));
    }
    queue.add(_g(0, 5));
    expect(queue.unsaved, 230);
    expect(sent, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [100, 100, 30]);
    expect(queue.unsaved, 0);
    // Still shown until the sheet is loaded again.
    expect(queue.entry('s0')?.score, 5);
    queue.forgetSaved();
    expect(queue.entry('s0'), isNull);
    queue.dispose();
  });

  testWidgets('no internet: keeps everything, tries again', (tester) async {
    var online = false;
    final sent = <num?>[];
    final queue = GradeQueue((g) async {
      if (!online) return const Err(NetworkFailure());
      sent.addAll(g.map((e) => e.score));
      return const Ok(null);
    })..add(_g(1));
    await tester.pump(const Duration(seconds: 1));
    expect(queue.failure, isA<NetworkFailure>());
    expect(queue.unsaved, 1);
    online = true;
    await tester.pump(GradeQueue.retryAfter);
    expect(sent, [10]);
    expect(queue.unsaved, 0);
    expect(queue.failure, isNull);
    queue.dispose();
  });

  testWidgets('a newer grade typed during a failed send wins', (tester) async {
    final answers = <Completer<Result<void>>>[];
    final sent = <num?>[];
    final queue = GradeQueue((g) {
      sent.addAll(g.map((e) => e.score));
      answers.add(Completer());
      return answers.last.future;
    })..add(_g(1, 7));
    await tester.pump(const Duration(seconds: 1));
    queue.add(_g(1, 9));
    expect(queue.unsaved, 1);
    answers.single.complete(const Err(NetworkFailure()));
    await tester.pump();
    await tester.pump(GradeQueue.retryAfter);
    answers.last.complete(const Ok(null));
    await tester.pump();
    expect(sent, [7, 9]);
    expect(queue.unsaved, 0);
    queue.dispose();
  });

  testWidgets('one refused grade does not hold back the others', (
    tester,
  ) async {
    final saved = <String>{};
    final queue = GradeQueue((g) async {
      if (g.any((e) => e.studentId == 's2')) {
        return const Err(NotFoundFailure());
      }
      saved.addAll(g.map((e) => e.studentId));
      return const Ok(null);
    });
    for (var i = 1; i <= 4; i++) {
      queue.add(_g(i));
    }
    await queue.flush();
    expect(saved, {'s1', 's3', 's4'});
    expect(queue.refused.single.entry.studentId, 's2');
    expect(queue.entry('s2'), isNull);
    expect(queue.unsaved, 0);
    queue.dispose();
  });
}
