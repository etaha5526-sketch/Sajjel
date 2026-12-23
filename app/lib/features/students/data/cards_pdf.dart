import 'dart:typed_data';

import 'package:centers_app/core/config/app_branding.dart';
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

/// A green top with the center's name and the gold mark, the student on one
/// side and the QR on the other (docs/BRAND.md).
class _CardView extends StatelessWidget {
  new(this.card, this.texts, {this.border = false});

  final StudentCard card;
  final CardTexts texts;
  final bool border;

  static PdfColor _color(int argb) => PdfColor.fromInt(argb);
  static final PdfColor _green = _color(AppColors.primary.toARGB32());
  static final PdfColor _bright = _color(AppColors.primaryBright.toARGB32());
  static final PdfColor _gold = _color(AppColors.accent.toARGB32());
  static final PdfColor _tint = _color(AppColors.tint.toARGB32());
  static final PdfColor _grey = _color(AppColors.neutral.toARGB32());
  static final _small = TextStyle(fontSize: 7, color: _grey);
  static final _strong = TextStyle(
    fontSize: 8,
    color: _green,
    fontWeight: FontWeight.bold,
  );

  @override
  Widget build(Context context) => Container(
    width: _card.width,
    height: _card.height,
    decoration: BoxDecoration(
      color: PdfColors.white,
      border: border ? Border.all(color: PdfColors.grey400, width: .5) : null,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _top(),
        Container(height: 2, color: _gold),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
            child: Row(
              children: [
                Expanded(child: _student()),
                SizedBox(width: 4),
                // As large as the card allows, to be read from further away;
                // scanners need the white margin around it.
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

  Widget _top() => Container(
    height: 30,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      gradient: LinearGradient(colors: [_bright, _green]),
    ),
    child: Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                texts.center,
                maxLines: 1,
                style: const TextStyle(
                  color: PdfColors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ),
        SizedBox(width: 8),
        // One sign: the name stands on the line of the mark, tucked under it.
        Transform.translate(
          offset: const PdfPoint(-.2, -2.9),
          child: Text(
            AppBranding.nameEn.toUpperCase(),
            textDirection: TextDirection.ltr,
            style: TextStyle(
              color: _gold,
              fontSize: 13,
              letterSpacing: 1.2,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        SvgImage(svg: AppBranding.markSvg, width: 17, height: 14),
      ],
    ),
  );

  Widget _student() {
    final code = card.activationCode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          card.name,
          maxLines: 2,
          style: TextStyle(
            color: _green,
            fontSize: 11,
            lineSpacing: -3,
            fontWeight: FontWeight.bold,
          ),
        ),
        if (card.grade case final grade?)
          Text(grade, maxLines: 1, style: _small),
        Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            color: _tint,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(texts.numberLabel, style: _small),
              Text(
                '${card.number}',
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  color: _green,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: 3),
        _code(texts.centerCodeLabel, texts.centerCode),
        if (code != null) _code(texts.activationLabel, code),
      ],
    );
  }

  Widget _code(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 7),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: _small),
        Text(value, textDirection: TextDirection.ltr, style: _strong),
      ],
    ),
  );
}
