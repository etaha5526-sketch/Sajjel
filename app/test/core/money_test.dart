import 'package:centers_app/core/money/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Money', () {
    test('constructs from pounds and piasters', () {
      expect(const Money.fromPounds(150).piasters, 15000);
      expect(const Money.fromPiasters(1999).piasters, 1999);
      expect(Money.zero.isZero, isTrue);
    });

    test('arithmetic stays in integers', () {
      const a = Money.fromPiasters(1050);
      const b = Money.fromPiasters(275);
      expect((a + b).piasters, 1325);
      expect((a - b).piasters, 775);
      expect((-a).piasters, -1050);
      expect((-a).isNegative, isTrue);
      expect(b.times(3).piasters, 825);
    });

    group('tryParse', () {
      test('accepts valid amounts', () {
        expect(Money.tryParse('150')?.piasters, 15000);
        expect(Money.tryParse('150.5')?.piasters, 15050);
        expect(Money.tryParse('150.05')?.piasters, 15005);
        expect(Money.tryParse(' 1,250.75 ')?.piasters, 125075);
        expect(Money.tryParse('0')?.piasters, 0);
      });

      test('rejects invalid amounts', () {
        for (final bad in ['', '-5', '1.234', 'abc', '1.2.3', '.5', '1e3']) {
          expect(Money.tryParse(bad), isNull, reason: bad);
        }
      });
    });

    group('allocateByBasisPoints', () {
      test('parts always sum to the total', () {
        const total = Money.fromPiasters(10001);
        final parts = total.allocateByBasisPoints([3333, 3333, 3334]);
        expect(parts.fold<int>(0, (s, m) => s + m.piasters), 10001);
        expect(parts.map((m) => m.piasters), [3334, 3333, 3334]);
      });

      test('exhaustive small amounts never lose a piaster', () {
        const splits = [
          [5000, 5000],
          [7000, 3000],
          [3333, 3333, 3334],
          [10000],
          [0, 10000],
          [2500, 2500, 2500, 2500],
        ];
        for (var p = 0; p <= 1000; p++) {
          for (final split in splits) {
            final parts = Money.fromPiasters(p).allocateByBasisPoints(split);
            expect(
              parts.fold<int>(0, (s, m) => s + m.piasters),
              p,
              reason: '$p by $split',
            );
            for (var i = 0; i < split.length; i++) {
              if (split[i] == 0) expect(parts[i].piasters, 0);
            }
          }
        }
      });

      test('negative amounts (voids) mirror positive allocation', () {
        final pos = const Money.fromPiasters(1001)
            .allocateByBasisPoints([6000, 4000]);
        final neg = const Money.fromPiasters(-1001)
            .allocateByBasisPoints([6000, 4000]);
        expect(neg.map((m) => m.piasters), pos.map((m) => -m.piasters));
      });

      test('rejects percentages that do not total 100%', () {
        expect(
          () => const Money.fromPounds(1).allocateByBasisPoints([5000, 4000]),
          throwsArgumentError,
        );
        expect(
          () => const Money.fromPounds(1).allocateByBasisPoints([11000, -1000]),
          throwsArgumentError,
        );
      });
    });

    group('format', () {
      test('Arabic with Western digits by default', () {
        expect(const Money.fromPiasters(125050).format(), '1,250.50 ج.م');
        expect(const Money.fromPiasters(5).format(), '0.05 ج.م');
        expect(const Money.fromPiasters(-1000).format(), '-10.00 ج.م');
      });

      test('English and Eastern Arabic digits', () {
        expect(
          const Money.fromPiasters(125050).format(locale: 'en'),
          'EGP 1,250.50',
        );
        expect(
          const Money.fromPiasters(125050).format(easternArabicDigits: true),
          '١,٢٥٠.٥٠ ج.م',
        );
      });
    });
  });
}
