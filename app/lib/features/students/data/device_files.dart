import 'dart:isolate';

import 'package:centers_app/features/students/data/cards_pdf.dart';
import 'package:centers_app/features/students/data/student_file.dart';
import 'package:centers_app/features/students/domain/student_files.dart';
import 'package:centers_app/features/students/domain/student_import.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

/// Heavy work runs off the UI thread.
class DeviceFiles implements StudentFiles {
  const new();

  @override
  Future<void> cards(
    List<StudentCard> cards,
    CardTexts texts, {
    bool share = false,
  }) async {
    final (regular, bold) = await (
      rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf'),
      rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'),
    ).wait;
    final bytes = await Isolate.run(
      () =>
          buildCards(cards, texts, regular: regular, bold: bold, single: share),
    );
    if (share) {
      await Printing.sharePdf(bytes: bytes, filename: 'student-card.pdf');
    } else {
      await Printing.layoutPdf(
        onLayout: (_) => bytes,
        name: 'student-cards',
        dynamicLayout: false,
      );
    }
  }

  static const int _maxBytes = 5 * 1024 * 1024;

  @override
  Future<List<ImportRow>?> pickStudents() async {
    const types = XTypeGroup(
      extensions: ['csv', 'xlsx'],
      mimeTypes: [
        'text/csv',
        'text/comma-separated-values',
        'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      ],
      uniformTypeIdentifiers: [
        'public.comma-separated-values-text',
        'org.openxmlformats.spreadsheetml.sheet',
      ],
    );
    final file = await openFile(acceptedTypeGroups: const [types]);
    if (file == null) return null;
    if (await file.length() > _maxBytes) {
      throw const FormatException('too large');
    }
    final bytes = await file.readAsBytes();
    return await Isolate.run(() => readStudents(readTable(bytes)));
  }
}
