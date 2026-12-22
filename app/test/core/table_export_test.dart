import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:centers_app/core/export/table_export.dart';
import 'package:flutter_test/flutter_test.dart';

ExportTable _table(int rows) => (
  title: 'فيزياء · مجموعة السبت',
  subtitle: 'السبت 19 ديسمبر 2026 · حضر 3 · غاب 1',
  headers: ['الرقم', 'الاسم', 'الصف', 'الحالة', 'الوقت'],
  rows: [
    for (var i = 0; i < rows; i++)
      ['${1001 + i}', 'أحمد عبد الرحمن', 'تالتة ثانوي', 'حضر', '4:05 م'],
  ],
);

ByteData _font(String weight) => ByteData.sublistView(
  File('assets/fonts/IBMPlexSansArabic-$weight.ttf').readAsBytesSync(),
);

void main() {
  test('CSV: Excel reads Arabic, and no cell runs as a formula', () {
    final text = utf8.decode(
      buildCsv((
        title: '',
        subtitle: '',
        headers: ['الاسم', 'x'],
        rows: [
          ['=1+1', '-2'],
          ['a,b "c"', 'سطر\nتاني'],
        ],
      )),
      allowMalformed: false,
    );
    expect(buildCsv(_table(1)).take(3), [0xEF, 0xBB, 0xBF]);
    expect(text, contains("'=1+1,'-2\r\n"));
    expect(text, contains('"a,b ""c""","سطر\nتاني"'));
  });

  test('PDF: a long list runs over pages in reasonable time', () async {
    final clock = Stopwatch()..start();
    final bytes = await buildTablePdf(
      _table(500),
      regular: _font('Regular'),
      bold: _font('Bold'),
    );
    expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(clock.elapsed, lessThan(const Duration(seconds: 20)));
    final out = Platform.environment['EXPORT_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });
}
