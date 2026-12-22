import 'package:centers_app/core/json.dart';
import 'package:centers_app/core/phone.dart';

/// Why a row cannot be imported. [wire] is what the server answers.
enum RowProblem {
  name('name'),
  phone('phone'),
  grade('grade'),
  notes('notes'),
  guardian('guardian'),
  number('number'),
  numberTaken('number_taken');

  new(this.wire);

  final String wire;
}

/// One student read from a file. [line] is the line in the file.
final class ImportRow {
  const new({required this.line, required this.data, this.problem});

  final int line;

  /// Ready to send.
  final Json data;
  final RowProblem? problem;

  String get name => data['name'] as String? ?? '';
}

/// The file has no column with the students' names.
final class NoNameColumnException implements Exception {
  const new();
}

const _headers = {
  'name': ['الاسم', 'اسم الطالب', 'الطالب', 'name', 'student name'],
  'grade': ['الصف', 'السنة', 'المرحلة', 'grade'],
  'phone': ['التليفون', 'الموبايل', 'رقم التليفون', 'تليفون الطالب', 'phone'],
  'guardian_name': ['ولي الأمر', 'اسم ولي الأمر', 'guardian'],
  'guardian_phone': [
    'تليفون ولي الأمر',
    'رقم ولي الأمر',
    'موبايل ولي الأمر',
    'guardian phone',
  ],
  'number': ['رقم الطالب', 'الرقم', 'الكود', 'number', 'id'],
  'notes': ['ملاحظات', 'notes'],
};

String _key(String text) => text
    .trim()
    .toLowerCase()
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp(r'\s+'), ' ');

/// Reads the students out of [table]; its first line names the columns. The
/// checks are the server's, so mistakes show before anything is sent.
List<ImportRow> readStudents(List<List<String>> table) {
  final columns = <String, int>{};
  if (table.isNotEmpty) {
    for (final (i, title) in table.first.indexed) {
      for (final MapEntry(:key, :value) in _headers.entries) {
        if (value.any((h) => _key(h) == _key(title))) {
          columns.putIfAbsent(key, () => i);
        }
      }
    }
  }
  if (!columns.containsKey('name')) throw const NoNameColumnException();

  return [
    for (final (i, cells) in table.indexed.skip(1))
      if (cells.any((c) => c.trim().isNotEmpty))
        _row(i + 1, (column) {
          final at = columns[column];
          final text = at == null || at >= cells.length ? '' : cells[at].trim();
          return text.isEmpty ? null : text;
        }),
  ];
}

ImportRow _row(int line, String? Function(String column) cell) {
  final name = cell('name');
  final grade = cell('grade');
  final notes = cell('notes');
  final phone = cell('phone');
  final guardian = cell('guardian_name');
  final guardianPhone = cell('guardian_phone');
  final number = cell('number');

  final phoneOk = phone == null ? null : Phone.tryParse(phone);
  final guardianOk = guardianPhone == null
      ? null
      : Phone.tryParse(guardianPhone);
  final digits = number == null ? null : Phone.westernDigits(number);
  final numberOk = digits == null ? null : int.tryParse(digits);

  return ImportRow(
    line: line,
    data: {
      'line': line,
      'name': name,
      'grade': ?grade,
      'phone': ?phoneOk,
      'guardian_name': ?guardian,
      'guardian_phone': ?guardianOk,
      'number': ?numberOk,
      'notes': ?notes,
    },
    problem: switch (null) {
      _ when name == null || name.length < 2 || name.length > 120 =>
        RowProblem.name,
      _ when phone != null && phoneOk == null => RowProblem.phone,
      _ when grade != null && grade.length > 60 => RowProblem.grade,
      _ when notes != null && notes.length > 500 => RowProblem.notes,
      _
          when guardianPhone != null && guardianOk == null ||
              (guardian == null) != (guardianPhone == null) ||
              guardian != null &&
                  (guardian.length < 2 || guardian.length > 120) =>
        RowProblem.guardian,
      _
          when number != null &&
              (numberOk == null || numberOk < 1 || numberOk > 999999999) =>
        RowProblem.number,
      _ => null,
    },
  );
}
