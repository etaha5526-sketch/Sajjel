import 'dart:typed_data';

import 'package:centers_app/core/theme/app_colors.dart';
import 'package:centers_app/features/students/domain/student_files.dart';
import 'package:centers_app/features/students/domain/student_models.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart';

/// A bank card, so it fits any wallet and laminating pouch.
const _card = PdfPageFormat(85.6 * PdfPageFormat.mm, 54 * PdfPageFormat.mm);

/// Ten cards on an A4 sheet with cutting lines, or with [single] one card per
/// page of its own size (to send to the student).
Future<Uint8List> buildCards(
  List<StudentCard> cards,
  CardTexts texts, {
  required ByteData regular,
  required ByteData bold,
  bool single = false,
}) {
  final doc = Document(
    theme: ThemeData.withFont(base: Font.ttf(regular), bold: Font.ttf(bold)),
  );
  Page page(PdfPageFormat format, Widget child) => Page(
    pageTheme: PageTheme(
      pageFormat: format,
      margin: EdgeInsets.zero,
      textDirection: TextDirection.rtl,
    ),
    build: (_) => Center(child: child),
  );
  if (single) {
    for (final c in cards) {
      doc.addPage(page(_card, _CardView(c, texts)));
    }
    return doc.save();
  }
  for (var i = 0; i < cards.length; i += 10) {
    final sheet = cards.skip(i).take(10).toList();
    doc.addPage(
      page(
        PdfPageFormat.a4,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var r = 0; r < 5; r++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var c = r * 2; c < r * 2 + 2; c++)
                    if (c < sheet.length)
                      _CardView(sheet[c], texts, border: true)
                    else
                      SizedBox(width: _card.width, height: _card.height),
                ],
              ),
          ],
        ),
      ),
    );
  }
  return doc.save();
}

class _CardView extends StatelessWidget {
  new(this.card, this.texts, {this.border = false});

  final StudentCard card;
  final CardTexts texts;
  final bool border;

  static final _ink = PdfColor.fromInt(AppColors.primary.toARGB32());
  static const _small = TextStyle(fontSize: 7.5);

  @override
  Widget build(Context context) {
    final code = card.activationCode;
    return Container(
      width: _card.width,
      height: _card.height,
      decoration: border
          ? BoxDecoration(
              border: Border.all(color: PdfColors.grey400, width: .5),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 24,
            color: _ink,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FittedBox(
              child: Text(
                texts.center,
                maxLines: 1,
                style: const TextStyle(
                  color: PdfColors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          card.name,
                          maxLines: 2,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (card.grade case final grade?)
                          Text(grade, maxLines: 1, style: _small),
                        Spacer(),
                        Text(texts.numberLabel, style: _small),
                        Text(
                          '${card.number}',
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            color: _ink,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${texts.centerCodeLabel}: ${texts.centerCode}',
                          style: _small,
                        ),
                        if (code != null)
                          Text(
                            '${texts.activationLabel}: $code',
                            style: _small,
                          ),
                      ],
                    ),
                  ),
                  SizedBox(width: 6),
                  // As large as the card allows, to be read from further
                  // away; scanners need the white margin around it.
                  BarcodeWidget(
                    barcode: Barcode.qrCode(
                      errorCorrectLevel: BarcodeQRCorrectionLevel.medium,
                    ),
                    data: card.qr,
                    drawText: false,
                    margin: const EdgeInsets.only(left: 7),
                    width: 103,
                    height: 96,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
