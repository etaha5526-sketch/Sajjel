import 'dart:isolate';
import 'dart:typed_data';

import 'package:centers_app/features/payments/domain/payment_repository.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart';
import 'package:printing/printing.dart';

class DeviceReceiptOutput implements ReceiptOutput {
  const new();

  @override
  Future<void> send(ReceiptPaper paper, {required bool share}) async {
    final (regular, bold) = await (
      rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf'),
      rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'),
    ).wait;
    final bytes = await Isolate.run(
      () => buildReceipt(paper, regular: regular, bold: bold),
    );
    if (share) {
      await Printing.sharePdf(bytes: bytes, filename: 'receipt.pdf');
    } else {
      await Printing.layoutPdf(
        onLayout: (_) => bytes,
        name: 'receipt',
        format: PdfPageFormat.roll80,
        dynamicLayout: false,
      );
    }
  }
}

/// One paper 80 mm wide and as long as needed.
Future<Uint8List> buildReceipt(
  ReceiptPaper paper, {
  required ByteData regular,
  required ByteData bold,
}) {
  final doc = Document(
    theme: ThemeData.withFont(
      base: Font.ttf(regular),
      bold: Font.ttf(bold),
    ).copyWith(defaultTextStyle: const TextStyle(fontSize: 9)),
  );
  const strong = TextStyle(fontWeight: FontWeight.bold);
  Widget line((String, String) l, {TextStyle? style}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 1),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.$1, style: style),
        SizedBox(width: 6),
        Expanded(
          child: Text(l.$2, textAlign: TextAlign.left, style: style ?? strong),
        ),
      ],
    ),
  );
  doc.addPage(
    Page(
      pageTheme: const PageTheme(
        pageFormat: PdfPageFormat.roll80,
        textDirection: TextDirection.rtl,
      ),
      build: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            paper.center,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          Text(paper.title, textAlign: TextAlign.center),
          Divider(thickness: .5),
          for (final l in paper.head) line(l),
          for (final b in paper.blocks) ...[
            Divider(thickness: .5),
            Text(b.title, style: strong),
            for (final l in b.lines) line(l),
          ],
          if (paper.total case final total?) ...[
            Divider(thickness: .5),
            line(
              total,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ],
        ],
      ),
    ),
  );
  return doc.save();
}
