import 'package:centers_app/core/json.dart';

/// A grade as people write it: `18`, `17.5`.
String scoreText(num score) =>
    score == score.roundToDouble() ? '${score.toInt()}' : '$score';

/// A typed grade between 0 and [max], with at most two decimals.
num? parseScore(String text, num max) {
  final clean = text.trim();
  if (!RegExp(r'^\d{1,4}(\.\d{1,2})?$').hasMatch(clean)) return null;
  final score = num.parse(clean);
  return score > max ? null : score;
}

/// What the teacher types in to make or change an exam.
typedef ExamInput = ({
  String subjectId,
  String? groupId,
  String title,
  num maxScore,
  String heldOn,
});

final class ExamRow {
  new fromJson(Json j)
    : id = j['id']! as String,
      subject = j['subject']! as String,
      group = j['group_name'] as String?,
      title = j['title']! as String,
      maxScore = j['max_score']! as num,
      heldOn = j['held_on']! as String,
      published = j['published']! as bool,
      graded = j['graded']! as int,
      average = j['average'] as num?;

  final String id;
  final String subject;
  final String? group;
  final String title;
  final num maxScore;

  /// `yyyy-MM-dd`.
  final String heldOn;

  /// The students see their grades.
  final bool published;
  final int graded;
  final num? average;
}

/// A student in the exam. Entered without a score: he did not sit it.
final class GradeRow {
  const new({
    required this.id,
    required this.number,
    required this.name,
    this.entered = false,
    this.score,
    this.changed = false,
  });

  new fromJson(Json j)
    : this(
        id: j['student_id']! as String,
        number: j['student_number']! as int,
        name: j['full_name']! as String,
        entered: j['entered'] == true,
        score: j['score'] as num?,
        changed: j['changed'] == true,
      );

  final String id;
  final int number;
  final String name;
  final bool entered;
  final num? score;

  /// His grade was changed at least once; the history tells how.
  final bool changed;

  GradeRow after(GradeEntry? entry) => entry == null
      ? this
      : GradeRow(
          id: id,
          number: number,
          name: name,
          entered: !entry.remove,
          score: entry.score,
          changed: changed || entered && (entry.remove || entry.score != score),
        );
}

/// One grade to save. A null score means he did not sit the exam; "remove"
/// takes back an entry made for the wrong student.
typedef GradeEntry = ({String studentId, num? score, bool remove});

/// Place among everybody who sat the exam. Tied: others got the same grade.
typedef Rank = ({int rank, bool tied});

Map<String, Rank> rankGrades(Iterable<GradeRow> rows) {
  final sat = [
    for (final r in rows)
      if (r.score != null) r,
  ]..sort((a, b) => b.score!.compareTo(a.score!));
  final ranks = <String, Rank>{};
  for (var i = 0; i < sat.length;) {
    var end = i + 1;
    while (end < sat.length && sat[end].score == sat[i].score) {
      end++;
    }
    for (var k = i; k < end; k++) {
      ranks[sat[k].id] = (rank: i + 1, tied: end - i > 1);
    }
    i = end;
  }
  return ranks;
}

final class ExamSheet {
  new fromJson(Json j)
    : id = j['id']! as String,
      subjectId = j['subject_id']! as String,
      subject = j['subject']! as String,
      groupId = j['group_id'] as String?,
      group = j['group_name'] as String?,
      teacher = j['teacher'] as String?,
      title = j['title']! as String,
      maxScore = j['max_score']! as num,
      heldOn = j['held_on']! as String,
      published = j['published']! as bool,
      canGrade = j['can_grade']! as bool,
      canEdit = j['can_edit']! as bool,
      students = jsonList(j['students'], GradeRow.fromJson);

  final String id;
  final String subjectId;
  final String subject;
  final String? groupId;
  final String? group;
  final String? teacher;
  final String title;
  final num maxScore;
  final String heldOn;
  final bool published;

  /// His subject, and the day of the exam has come.
  final bool canGrade;
  final bool canEdit;
  final List<GradeRow> students;
}

/// One change of a grade that was already entered.
final class GradeChange {
  new fromJson(Json j)
    : at = DateTime.parse(j['changed_at']! as String),
      from = j['old_score'] as num?,
      to = j['new_score'] as num?,
      removed = j['removed']! as bool,
      reason = j['reason'] as String?,
      by = j['changed_by'] as String?;

  final DateTime at;
  final num? from;
  final num? to;
  final bool removed;
  final String? reason;
  final String? by;
}

/// One exam of a student.
final class StudentExam {
  new fromJson(Json j)
    : id = j['id']! as String,
      subjectId = j['subject_id']! as String,
      subject = j['subject']! as String,
      title = j['title']! as String,
      heldOn = j['held_on']! as String,
      maxScore = j['max_score']! as num,
      score = j['score'] as num?,
      published = j['published']! as bool,
      rank = j['rank'] == null
          ? null
          : (rank: j['rank']! as int, tied: j['tied']! as bool),
      average = j['average'] as num?;

  final String id;
  final String subjectId;
  final String subject;
  final String title;
  final String heldOn;
  final num maxScore;

  /// Null: he did not sit it.
  final num? score;
  final bool published;
  final Rank? rank;

  /// Of everybody who sat it. Never sent to the student.
  final num? average;

  double? get percent => score == null ? null : score! * 100 / maxScore;
  double? get averagePercent =>
      average == null ? null : average! * 100 / maxScore;
}

typedef SubjectName = ({String id, String title});

final class StudentExams {
  new fromJson(Json j)
    : number = j['student_number']! as int,
      name = j['full_name']! as String,
      noteSubjects = jsonList(
        j['note_subjects'],
        (s) => (id: s['id']! as String, title: s['title']! as String),
      ),
      exams = jsonList(j['exams'], StudentExam.fromJson);

  final int number;
  final String name;

  /// The subjects the signed-in teacher may write a note on.
  final List<SubjectName> noteSubjects;

  /// Newest first.
  final List<StudentExam> exams;

  /// The subjects that have exams, the latest one first.
  List<SubjectName> get subjects =>
      {for (final e in exams) (id: e.subjectId, title: e.subject)}.toList();
}

/// What a teacher writes about a student. The center always reads it.
final class TeacherNote {
  new fromJson(Json j)
    : id = j['id']! as String,
      subjectId = j['subject_id']! as String,
      subject = j['subject']! as String,
      teacher = j['teacher']! as String,
      body = j['body']! as String,
      createdAt = DateTime.parse(j['created_at']! as String),
      inGuardianReport = j['in_guardian_report'] as bool?,
      visibleToStudent = j['visible_to_student'] as bool?,
      mine = j['mine']! as bool;

  final String id;
  final String subjectId;
  final String subject;
  final String teacher;
  final String body;
  final DateTime createdAt;

  /// Null when the student himself reads it.
  final bool? inGuardianReport;
  final bool? visibleToStudent;

  /// Written by the signed-in teacher, who alone may change it.
  final bool mine;
}

typedef NoteInput = ({
  String studentId,
  String subjectId,
  String body,
  bool inGuardianReport,
  bool visibleToStudent,
});

/// Averages, best and worst are percentages.
final class ReportExam {
  new fromJson(Json j)
    : id = j['id']! as String,
      title = j['title']! as String,
      subject = j['subject']! as String,
      heldOn = j['held_on']! as String,
      graded = j['graded']! as int,
      missed = j['missed']! as int,
      average = j['average'] as num?,
      best = j['best'] as num?,
      worst = j['worst'] as num?;

  final String id;
  final String title;
  final String subject;
  final String heldOn;
  final int graded;
  final int missed;
  final num? average;
  final num? best;
  final num? worst;
}

final class ReportStudent {
  new fromJson(Json j)
    : id = j['student_id']! as String,
      number = j['student_number']! as int,
      name = j['full_name']! as String,
      graded = j['graded']! as int,
      missed = j['missed']! as int,
      average = j['average'] as num?;

  final String id;
  final int number;
  final String name;
  final int graded;
  final int missed;
  final num? average;
}

final class GradesReport {
  new fromJson(Json j)
    : average = j['average'] as num?,
      studentCount = j['students_count']! as int,
      exams = jsonList(j['exams'], ReportExam.fromJson),
      students = jsonList(j['students'], ReportStudent.fromJson);

  final num? average;

  /// Everybody in these exams; [students] holds the first ones only.
  final int studentCount;
  final List<ReportExam> exams;

  /// Best average first.
  final List<ReportStudent> students;
}
