import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Reads a spreadsheet as text cells: the first sheet of an .xlsx file, or a
/// UTF-8 .csv file. Throws a [FormatException] when it is neither.
List<List<String>> readTable(Uint8List bytes) =>
    bytes.length > 2 && bytes[0] == 0x50 && bytes[1] == 0x4B
    ? _xlsx(bytes)
    : parseCsv(utf8.decode(bytes));

/// Quoted cells may hold separators, quotes (doubled) and line breaks. The
/// separator is the one used most in the first line.
List<List<String>> parseCsv(String source) {
  final text = source.startsWith('\uFEFF') ? source.substring(1) : source;
  final first = text.split('\n').first;
  final separator = [',', ';', '\t'].reduce(
    (a, b) => b.allMatches(first).length > a.allMatches(first).length ? b : a,
  );
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  void endCell() {
    row.add(cell.toString());
    cell.clear();
  }

  void endRow() {
    endCell();
    rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == separator) {
      endCell();
    } else if (c == '\n') {
      endRow();
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

/// A small file can unpack to an enormous one.
const int _maxUnpacked = 40 * 1024 * 1024;

List<List<String>> _xlsx(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } on Object {
    throw const FormatException('not a spreadsheet');
  }
  XmlDocument? part(String path) {
    final file = zip.findFile(path);
    if (file == null) return null;
    if (file.size > _maxUnpacked) throw const FormatException('too large');
    return XmlDocument.parse(utf8.decode(file.content));
  }

  Iterable<XmlElement> all(XmlNode? node, String name) =>
      node?.findAllElements(name, namespaceUri: '*') ?? const [];

  final shared = [
    for (final si in all(part('xl/sharedStrings.xml'), 'si'))
      // Phonetic hints (rPh) are not part of the text.
      all(si, 't')
          .where((t) => t.parentElement?.localName != 'rPh')
          .map((t) => t.innerText)
          .join(),
  ];

  // The first sheet in the workbook's order, through its relation id.
  final id = all(part('xl/workbook.xml'), 'sheet').firstOrNull?.attributes
      .where((a) => a.localName == 'id' && a.namespacePrefix != null)
      .firstOrNull
      ?.value;
  final target = all(part('xl/_rels/workbook.xml.rels'), 'Relationship')
      .where((r) => r.getAttribute('Id') == id)
      .firstOrNull
      ?.getAttribute('Target');
  final sheet = target == null
      ? null
      : part(target.startsWith('/') ? target.substring(1) : 'xl/$target');
  if (sheet == null) throw const FormatException('not a spreadsheet');

  final rows = <List<String>>[];
  for (final r in all(sheet, 'row')) {
    // Empty lines may be left out of the file; keep the line numbers right.
    final line = int.tryParse(r.getAttribute('r') ?? '') ?? rows.length + 1;
    if (line > 100000) throw const FormatException('too large');
    while (rows.length < line - 1) {
      rows.add(const []);
    }
    final cells = <String>[];
    for (final c in all(r, 'c')) {
      final column = _column(c.getAttribute('r')) ?? cells.length;
      if (column > 500) continue;
      while (cells.length <= column) {
        cells.add('');
      }
      cells[column] = _cell(c, all, shared);
    }
    rows.add(cells);
  }
  return rows;
}

String _cell(
  XmlElement c,
  Iterable<XmlElement> Function(XmlNode?, String) all,
  List<String> shared,
) {
  final type = c.getAttribute('t');
  if (type == 'inlineStr') return all(c, 't').map((t) => t.innerText).join();
  final value = all(c, 'v').firstOrNull?.innerText ?? '';
  if (type == 's') {
    final i = int.tryParse(value);
    return i != null && i >= 0 && i < shared.length ? shared[i] : '';
  }
  if (type != null && type != 'n') return value;
  // Excel may write a long number as 1.0123456789E9.
  final n = num.tryParse(value);
  return n != null && n == n.roundToDouble() && n.abs() < 1e15
      ? n.toInt().toString()
      : value;
}

/// `BC12` → 54.
int? _column(String? ref) {
  if (ref == null) return null;
  var n = 0;
  for (final unit in ref.codeUnits) {
    if (unit < 0x41 || unit > 0x5A) break;
    n = n * 26 + unit - 0x40;
  }
  return n == 0 ? null : n - 1;
}
