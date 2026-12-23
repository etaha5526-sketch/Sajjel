import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:centers_app/core/theme/app_colors.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart';
import 'package:share_plus/share_plus.dart';

/// A list to print or open in a spreadsheet. The first column is on the right.
typedef ExportTable = ({
  String title,
  String subtitle,
  List<String> headers,
  List<List<String>> rows,
});

enum ExportFormat { pdf, csv }

abstract interface class TableExport {
  /// Opens the phone's share sheet with the file.
  Future<void> share(ExportTable table, ExportFormat format);

  /// The same with one zip file that holds a CSV file for each name.
  Future<void> shareAll(Map<String, ExportTable> files);
}

final tableExportProvider = Provider<TableExport>(
  (ref) => const DeviceTableExport(),
);

class DeviceTableExport implements TableExport {
  const new();

  @override
  Future<void> share(ExportTable table, ExportFormat format) async {
    final Uint8List bytes;
    switch (format) {
      case ExportFormat.csv:
        bytes = buildCsv(table);
      case ExportFormat.pdf:
        final (regular, bold) = await (
          rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf'),
          rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'),
        ).wait;
        bytes = await Isolate.run(
          () => buildTablePdf(table, regular: regular, bold: bold),
        );
    }
    await _send(bytes, 'report.${format.name}', switch (format) {
      ExportFormat.pdf => 'application/pdf',
      ExportFormat.csv => 'text/csv',
    });
  }

  @override
  Future<void> shareAll(Map<String, ExportTable> files) async => await _send(
    await Isolate.run(() => buildZip(files)),
    'center.zip',
    'application/zip',
  );

  Future<void> _send(Uint8List bytes, String name, String mimeType) async {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, name: name, mimeType: mimeType)],
        fileNameOverrides: [name],
      ),
    );
  }
}

Uint8List buildZip(Map<String, ExportTable> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.addFile(ArchiveFile.bytes('$key.csv', buildCsv(value)));
  }
  return ZipEncoder().encodeBytes(archive);
}

/// UTF-8 with a byte order mark, so Excel shows Arabic correctly.
Uint8List buildCsv(ExportTable table) {
  String cell(String value) {
    // A name like "=1+1" must stay text when a spreadsheet opens the file.
    final safe = RegExp(r'^[=+\-@\t\r]').hasMatch(value) ? "'$value" : value;
    return RegExp('[",\n\r]').hasMatch(safe)
        ? '"${safe.replaceAll('"', '""')}"'
        : safe;
  }

  final text = StringBuffer('\uFEFF');
  for (final row in [table.headers, ...table.rows]) {
    text.write('${row.map(cell).join(',')}\r\n');
  }
  return utf8.encode(text.toString());
}

Future<Uint8List> buildTablePdf(
  ExportTable table, {
  required ByteData regular,
  required ByteData bold,
}) {
  final doc = Document(
    theme: ThemeData.withFont(base: Font.ttf(regular), bold: Font.ttf(bold)),
  );
  final ink = PdfColor.fromInt(AppColors.primary.toARGB32());
  doc.addPage(
    MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const EdgeInsets.all(32),
      textDirection: TextDirection.rtl,
      // The default stops at 20 pages.
      maxPages: 200,
      footer: (context) => Align(
        child: Text(
          '${context.pageNumber} / ${context.pagesCount}',
          textDirection: TextDirection.ltr,
          style: const TextStyle(fontSize: 9),
        ),
      ),
      build: (_) => [
        Text(
          table.title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: ink,
          ),
        ),
        if (table.subtitle.isNotEmpty) Text(table.subtitle),
        SizedBox(height: 12),
        TableHelper.fromTextArray(
          // The table lays its columns out from the left in any direction.
          headers: table.headers.reversed.toList(),
          data: [for (final row in table.rows) row.reversed.toList()],
          headerStyle: const TextStyle(
            color: PdfColors.white,
            fontWeight: FontWeight.bold,
            fontSize: 10,
          ),
          headerDecoration: BoxDecoration(color: ink),
          cellStyle: const TextStyle(fontSize: 10),
          cellAlignment: AlignmentDirectional.centerStart,
          headerAlignment: AlignmentDirectional.centerStart,
          cellPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          border: TableBorder.all(color: PdfColors.grey400, width: .5),
        ),
      ],
    ),
  );
  return doc.save();
}
