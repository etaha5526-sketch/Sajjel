import 'dart:convert';
import 'dart:io';

import 'package:centers_app/core/money/money.dart';
import 'package:centers_app/features/catalog/domain/catalog_models.dart';
import 'package:centers_app/features/payments/data/receipt_pdf.dart';
import 'package:centers_app/features/payments/domain/payment_models.dart';
import 'package:centers_app/features/payments/domain/sale.dart';
import 'package:centers_app/features/payments/presentation/receipt_text.dart';
import 'package:centers_app/l10n/gen/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/fake_payments.dart';

const _price = Money.fromPiasters(20000);

SaleItem _item(SubscriptionKind kind, {int? sessions, int? days}) => SaleItem(
  kind: kind,
  title: 'x',
  price: _price,
  subjectIds: {'sub1', if (kind == SubscriptionKind.package) 'sub2'},
  sessions: sessions,
  days: days,
);

final SaleItem _bundle = _item(
  SubscriptionKind.sessionBundle,
  sessions: 2,
  days: 30,
);
final SaleItem _package = _item(SubscriptionKind.package, days: 30);
final SaleItem _month = _item(SubscriptionKind.monthly);

StudentAccount _account(List<Map<String, Object?>> subs) =>
    StudentAccount.fromJson({
      ...FakePayments().accountJson,
      'subscriptions': subs,
    });

List<String> _starts(SaleItem item, List<Map<String, Object?>> subs) => [
  for (final s in saleStarts(item, _account(subs)))
    '${s.date} ${s.reason.name}',
];

ByteData _font(String weight) => ByteData.sublistView(
  File('assets/fonts/IBMPlexSansArabic-$weight.ttf').readAsBytesSync(),
);

void main() {
  test('days and months do not depend on the phone or on daylight saving', () {
    expect(addDays('2026-12-31', 1), '2027-01-01');
    expect(addDays('2026-04-23', 2), '2026-04-25');
    expect(addDays('2027-03-01', -1), '2027-02-28');
    expect(monthStart('2026-12-22'), '2026-12-01');
    expect(monthStart('2026-12-22', 1), '2027-01-01');
    expect(_month.endsOn('2027-02-01'), '2027-02-28');
    expect(_bundle.endsOn('2026-12-22'), '2027-01-20');
  });

  test('what is on sale: no single sessions', () {
    final items = saleItems(
      [
        Subject.fromJson(const {
          'id': 'sub1',
          'name': 'فيزياء',
          'subject_prices': [
            {'id': 'a', 'model': 'monthly', 'amount_piasters': 1},
            {'id': 'b', 'model': 'per_session', 'amount_piasters': 2},
            {
              'id': 'c',
              'model': 'session_bundle',
              'amount_piasters': 3,
              'sessions_count': 4,
              'validity_days': 30,
            },
          ],
        }),
      ],
      [
        Package.fromJson(const {
          'id': 'k',
          'name': 'علمي',
          'package_versions': [
            {
              'id': 'v',
              'price_piasters': 9,
              'validity_days': 30,
              'package_subjects': [
                {'subject_id': 'sub1', 'share_bp': 10000},
              ],
            },
          ],
        }),
      ],
    );
    expect(
      [for (final i in items) i.priceId ?? i.packageVersionId],
      ['v', 'a', 'c'],
    );
    final old = Subscription.fromJson(
      FakePayments.subscription('m', 'monthly', '2026-12-01', '2026-12-31'),
    );
    expect([for (final i in items) i.renews(old)], [false, true, false]);
  });

  test('unpaid sessions that move into the subscription (A68)', () {
    final account = _account([
      FakePayments.door('d3', '2026-12-20'),
      FakePayments.door('d1', '2026-12-05'),
      FakePayments.door('d2', '2026-12-12'),
      {...FakePayments.door('part', '2026-12-13'), 'paid_piasters': 1000},
      {...FakePayments.door('cut', '2026-12-14'), 'discount_piasters': 1000},
      {
        ...FakePayments.door('other', '2026-12-15'),
        'subject_ids': ['sub9'],
      },
    ]);
    List<String> ids(SaleItem item, String start) => [
      for (final s in coveredSessions(item, start, account)) s.id,
    ];
    expect(ids(_bundle, '2026-12-05'), ['d1', 'd2'], reason: 'two sessions');
    expect(ids(_bundle, '2026-12-12'), ['d2', 'd3']);
    expect(ids(_package, '2026-12-05'), ['d1', 'd2', 'd3']);
    expect(ids(_month, '2026-12-01'), ['d1', 'd2', 'd3']);
    expect(ids(_month, '2027-01-01'), isEmpty);
    expect(ids(_bundle, '2026-12-22'), isEmpty);
  });

  test('when it starts', () {
    Map<String, Object?> sub(String kind, String from, String to) =>
        FakePayments.subscription(from, kind, from, to);
    expect(_starts(_month, []), [
      '2026-12-01 thisMonth',
      '2027-01-01 nextMonth',
    ]);
    final december = sub('monthly', '2026-12-01', '2026-12-31');
    expect(_starts(_month, [december]), ['2027-01-01 nextMonth']);
    expect(
      _starts(_month, [
        december,
        {...sub('monthly', '2027-01-01', '2027-01-31'), 'state': 'upcoming'},
      ]),
      isEmpty,
    );
    expect(_starts(_bundle, []), ['2026-12-22 today']);
    expect(
      _starts(_bundle, [
        FakePayments.door('d', '2026-12-10'),
        FakePayments.door('old', '2026-11-20'),
        sub('session_bundle', '2026-12-01', '2026-12-30'),
      ]),
      [
        '2026-12-10 unpaidSession',
        '2026-12-22 today',
        '2026-12-31 afterCurrent',
      ],
    );
    final package = {
      ...sub('package', '2026-12-01', '2026-12-30'),
      'subject_ids': ['sub1', 'sub2'],
    };
    expect(_starts(_package, [package]), [
      '2026-12-31 afterCurrent',
      '2026-12-22 today',
    ]);
    expect(_starts(_bundle, [package]), ['2026-12-22 today']);
  });

  group('receipt', () {
    late AppLocalizations l10n;
    setUpAll(() async {
      await initializeDateFormatting('ar');
      l10n = await AppLocalizations.delegate.load(const Locale('ar'));
    });
    Receipt receipt(String id, [Map<String, Object?> more = const {}]) =>
        Receipt.fromJson({...FakePayments.receipt(id), ...more});

    test('says everything, and adds up several', () {
      final paper = receiptPaper(l10n, [receipt('p7'), receipt('p8')]);
      expect(paper.center, 'سنتر النور');
      expect(paper.head, contains((l10n.receiptCollector, 'منى')));
      expect(paper.head.map((l) => l.$2), contains(contains('4:05')));
      expect(
        [for (final b in paper.blocks) b.lines.first.$2],
        ['2026-7', '2026-8'],
      );
      expect(
        paper.blocks.first.lines,
        containsAll([
          (l10n.receiptPaid, '200.00 ج.م'),
          (l10n.receiptLeft, '100.00 ج.م'),
          (l10n.receiptSessions, '4'),
        ]),
      );
      expect(paper.total, (l10n.receiptTotal, '400.00 ج.م'));
      expect(receiptPaper(l10n, [receipt('p7')]).total, isNull);
    });

    test('a refund and a cancelled receipt say so', () {
      final refund = receiptPaper(l10n, [
        receipt('p9', {
          'kind': 'refund',
          'amount_piasters': -5000,
          'reverses': '2026-7',
          'reason': 'سافر',
        }),
      ]);
      expect(refund.title, l10n.receiptRefund);
      expect(
        refund.blocks.single.lines,
        containsAll([
          (l10n.receiptOf, '2026-7'),
          (l10n.receiptReturned, '50.00 ج.م'),
          (l10n.receiptReason, 'سافر'),
        ]),
      );
      final cancelled = receiptPaper(l10n, [
        receipt('p7', {'voided': true, 'returned_piasters': 20000}),
      ]);
      expect(cancelled.blocks.single.lines[1].$1, l10n.receiptCancelledMark);
    });

    test('PDF is 80 mm wide and grows with its lines', () async {
      final heights = <double>[];
      for (final count in [1, 3]) {
        final bytes = await buildReceipt(
          receiptPaper(l10n, [
            for (var i = 0; i < count; i++) receipt('p${7 + i}'),
          ]),
          regular: _font('Regular'),
          bold: _font('Bold'),
        );
        final box = RegExp(r'/MediaBox\s*\[\s*0 0 ([\d.]+) ([\d.]+)')
            .firstMatch(latin1.decode(bytes))!;
        expect(double.parse(box[1]!), closeTo(226.8, .1));
        heights.add(double.parse(box[2]!));
        final out = Platform.environment['RECEIPT_OUT'];
        if (out != null) File('$out/r$count.pdf').writeAsBytesSync(bytes);
      }
      expect(heights.last, greaterThan(heights.first));
      expect(heights.last, lessThan(1500));
    });
  });
}
