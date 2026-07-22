import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/money/money.dart';

void main() {
  group('Money construction & parsing', () {
    test('rupees factory', () {
      expect(Money.rupees(123, 45).paise, 12345);
      expect(Money.rupees(1).paise, 100);
      expect(Money.rupees(-5, 50).paise, -550);
    });

    test('rejects invalid paise part', () {
      expect(() => Money.rupees(1, 100), throwsArgumentError);
    });

    test('parseRupees pads fractional part correctly', () {
      expect(Money.parseRupees('123').paise, 12300);
      expect(Money.parseRupees('123.4').paise, 12340); // .4 -> 40 paise
      expect(Money.parseRupees('123.45').paise, 12345);
      expect(Money.parseRupees('0.05').paise, 5);
      expect(Money.parseRupees('-7.20').paise, -720);
      expect(Money.parseRupees('1,23,456.78').paise, 12345678);
    });

    test('parseRupees rejects >2 decimals', () {
      expect(() => Money.parseRupees('1.234'), throwsFormatException);
      expect(() => Money.parseRupees('abc'), throwsFormatException);
    });
  });

  group('Money arithmetic', () {
    test('add/subtract/negate stay exact', () {
      final a = Money.rupees(10, 10);
      final b = Money.rupees(0, 90);
      expect((a + b).paise, 1100);
      expect((a - b).paise, 920);
      expect((-a).paise, -1010);
    });

    test('comparisons', () {
      expect(Money.rupees(5) > Money.rupees(4), isTrue);
      expect(Money.rupees(5) <= Money.rupees(5), isTrue);
      expect(const Money(-1).isNegative, isTrue);
      expect(Money.zero.isZero, isTrue);
    });

    test('no float drift over many additions', () {
      // 0.1 + 0.1 + ... 10 times == exactly 1.00 (the classic float trap).
      var sum = Money.zero;
      for (var i = 0; i < 10; i++) {
        sum = sum + Money.parseRupees('0.10');
      }
      expect(sum.paise, 100);
    });
  });

  group('Money formatting (display edge, Indian grouping)', () {
    test('formats with Indian digit groups', () {
      expect(Money.rupees(123456, 78).format(), '₹1,23,456.78');
      expect(Money.rupees(1000).format(), '₹1,000.00');
      expect(Money.rupees(100000).format(), '₹1,00,000.00');
      expect(Money.rupees(1, 5).format(), '₹1.05');
      expect(const Money(-550).format(), '-₹5.50');
    });

    test('symbol can be suppressed', () {
      expect(Money.rupees(50).format(symbol: false), '50.00');
    });
  });
}
