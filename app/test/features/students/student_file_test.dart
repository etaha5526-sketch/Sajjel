// XML pieces are joined without spaces on purpose.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:centers_app/core/phone.dart';
import 'package:centers_app/features/students/data/cards_pdf.dart';
import 'package:centers_app/features/students/data/student_file.dart';
import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _rel =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

Uint8List _xlsx(String rows, {String shared = '', String prefix = ''}) {
  final x = prefix.isEmpty ? '' : '$prefix:';
  final ns = prefix.isEmpty ? 'xmlns' : 'xmlns:$prefix';
  final zip = Archive();
  void add(String path, String xml) =>
      zip.addFile(ArchiveFile.bytes(path, utf8.encode(xml)));
  add(
    'xl/workbook.xml',
    '<${x}workbook $ns="$_main" xmlns:r="$_rel"><${x}sheets>'
        '<${x}sheet name="A" sheetId="7" r:id="rId3"/>'
        '<${x}sheet name="B" sheetId="1" r:id="rId1"/>'
        '</${x}sheets></${x}workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId3" Target="worksheets/sheet2.xml"/>'
        '</Relationships>',
  );
  add('xl/sharedStrings.xml', '<${x}sst $ns="$_main">$shared</${x}sst>');
  add('xl/worksheets/sheet1.xml', '<worksheet xmlns="$_main"/>');
  add(
    'xl/worksheets/sheet2.xml',
    '<${x}worksheet $ns="$_main"><${x}sheetData>$rows'
        '</${x}sheetData></${x}worksheet>',
  );
  return Uint8List.fromList(ZipEncoder().encode(zip));
}

ByteData _font(String weight) => ByteData.sublistView(
  File('assets/fonts/IBMPlexSansArabic-$weight.ttf').readAsBytesSync(),
);

void main() {
  test('phones: Arabic digits, separators and a lost first zero', () {
    expect(Phone.tryParse('٠١٠٠ ١٢٣-٤٥٦٧'), '01001234567');
    expect(Phone.tryParse('1001234567'), '01001234567');
    expect(Phone.tryParse('+20 100 123 4567'), '+201001234567');
    expect(Phone.tryParse('0223456789'), '0223456789');
    expect(Phone.tryParse('123'), isNull);
    expect(Phone.tryParse('01001234567 / 0111'), isNull);
    expect(Phone.tryParse(''), isNull);
  });

  test('csv: quotes, line breaks, separators, BOM', () {
    expect(parseCsv('\uFEFFa,b\r\n"x, ""y""\nz",2\r\n'), [
      ['a', 'b'],
      ['x, "y"\nz', '2'],
    ]);
    expect(parseCsv('a;b\n1,5;2'), [
      ['a', 'b'],
      ['1,5', '2'],
    ]);
    expect(parseCsv('a,b\n1,'), [
      ['a', 'b'],
      ['1', ''],
    ]);
    expect(parseCsv(''), isEmpty);
  });

  test('xlsx: first sheet by order, shared text, gaps, long numbers', () {
    for (final prefix in ['', 'x']) {
      final x = prefix.isEmpty ? '' : '$prefix:';
      final table = readTable(
        _xlsx(
          prefix: prefix,
          shared:
              '<${x}si><${x}t>الاسم</${x}t></${x}si>'
              '<${x}si><${x}r><${x}t>أحمد </${x}t></${x}r><${x}r><${x}t>علي</${x}t></${x}r>'
              '<${x}rPh><${x}t>no</${x}t></${x}rPh></${x}si>',
          '<${x}row r="1"><${x}c r="A1" t="s"><${x}v>0</${x}v></${x}c>'
          '<${x}c r="C1" t="inlineStr"><${x}is><${x}t>التليفون</${x}t></${x}is></${x}c></${x}row>'
          '<${x}row r="3"><${x}c r="A3" t="s"><${x}v>1</${x}v></${x}c>'
          '<${x}c r="C3"><${x}v>1.001234567E9</${x}v></${x}c></${x}row>',
        ),
      );
      expect(table, [
        ['الاسم', '', 'التليفون'],
        <String>[],
        ['أحمد علي', '', '1001234567'],
      ]);
      final row = readStudents(table).single;
      expect(row.line, 3);
      expect(row.problem, isNull);
      expect(row.data['phone'], '01001234567');
    }
  });

  test('a file that is not a table is refused', () {
    expect(
      () => readTable(Uint8List.fromList([0x50, 0x4B, 3, 4, 5])),
      throwsFormatException,
    );
    expect(
      () => readTable(Uint8List.fromList([0xC7, 0xE1, 0xC7])),
      throwsFormatException,
    );
    expect(
      () => readStudents([
        ['حاجة', 'تانية'],
      ]),
      throwsA(isA<NoNameColumnException>()),
    );
  });

  test('rows are checked like the server checks them', () {
    final rows = readStudents([
      ['اسم الطالب', 'ولي الامر', 'رقم ولى الأمر', 'رقم الطالب', 'الموبايل'],
      ['أحمد', 'علي', '01100000000', '٥٠', ''],
      ['', '', '', '1', ''],
      ['', '', '', '', ''],
      ['منى', 'علي', '', '', ''],
      ['منى', '', '01100000000', '', ''],
      ['منى', '', '', '0', ''],
      ['منى', '', '', 'abc', ''],
      ['منى', '', '', '', '12'],
      ['منى'],
    ]);
    expect(
      [for (final r in rows) (r.line, r.problem)],
      [
        (2, null),
        (3, RowProblem.name),
        (5, RowProblem.guardian),
        (6, RowProblem.guardian),
        (7, RowProblem.number),
        (8, RowProblem.number),
        (9, RowProblem.phone),
        (10, null),
      ],
    );
    expect(rows.first.data, {
      'line': 2,
      'name': 'أحمد',
      'guardian_name': 'علي',
      'guardian_phone': '01100000000',
      'number': 50,
    });
  });

  test('5,000 rows are read without holding the caller', () async {
    final csv = StringBuffer('الاسم,الصف,التليفون\n');
    for (var i = 0; i < 5000; i++) {
      csv.writeln('طالب رقم $i,تالتة,0100${'$i'.padLeft(7, '0')}');
    }
    final bytes = utf8.encode(csv.toString());
    final watch = Stopwatch()..start();
    final rows = await Isolate.run(() => readStudents(readTable(bytes)));
    expect(rows, hasLength(5000));
    expect(rows.every((r) => r.problem == null), isTrue);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('cards: ten on a sheet, or one page each to send', () async {
    final cards = [
      for (var i = 0; i < 11; i++)
        StudentCard(
          number: 1001 + i,
          name: i == 0
              ? 'عبد الرحمن محمد عبد المنعم السيد الشرقاوي أبو العينين'
              : 'مريم أحمد',
          grade: 'تالتة ثانوي',
          token: '0123456789ABCDEF',
          activationCode: i.isEven ? 'ABCD2345' : null,
        ),
    ];
    const texts = (
      center: 'سنتر النور',
      centerCode: 'nour1',
      centerCodeLabel: 'كود السنتر',
      numberLabel: 'رقم الطالب',
      activationLabel: 'كود التفعيل',
    );
    for (final (single, pages) in [(false, 2), (true, 11)]) {
      final bytes = await buildCards(
        cards,
        texts,
        regular: _font('Regular'),
        bold: _font('Bold'),
        single: single,
      );
      final text = latin1.decode(bytes);
      expect(text, startsWith('%PDF'));
      expect(RegExp(r'/Type\s*/Page\b').allMatches(text), hasLength(pages));
      final out = Platform.environment['CARDS_OUT'];
      if (out != null) File('$out/cards-$single.pdf').writeAsBytesSync(bytes);
    }
  });
}
