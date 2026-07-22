import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/money/quantity.dart';

void main() {
  group('Quantity parsing & formatting', () {
    test('parse to milli-units', () {
      expect(Quantity.parse('2').milli, 2000);
      expect(Quantity.parse('2.5').milli, 2500);
      expect(Quantity.parse('0.250').milli, 250);
      expect(Quantity.units(3).milli, 3000);
    });

    test('rejects >3 decimals', () {
      expect(() => Quantity.parse('1.2345'), throwsFormatException);
    });

    test('format trims trailing zeros', () {
      expect(const Quantity(2500).format(), '2.5');
      expect(const Quantity(3000).format(), '3');
      expect(const Quantity(250).format(), '0.25');
      expect(const Quantity(-1500).format(), '-1.5');
    });
  });

  group('Pack ⇄ base reconciliation (whole bags AND loose kg)', () {
    // 50 kg bag, base unit = kg.
    const bag = PackConversion(50 * Quantity.scale);

    test('2 whole bags == 100 kg exactly', () {
      expect(bag.packsToQuantity(2).milli, Quantity.parse('100').milli);
    });

    test('2 bags + 2.5 kg loose reconcile exactly', () {
      final total = bag.packsToQuantity(2) + Quantity.parse('2.5');
      expect(total.milli, 102500); // 102.5 kg, no float drift
      expect(total.format(), '102.5');
    });

    test('split recovers whole packs + loose remainder', () {
      final q = Quantity.parse('102.5');
      final r = bag.split(q);
      expect(r.wholePacks, 2);
      expect(r.looseRemainder.format(), '2.5');
    });
  });

  group('lineAmountPaise (qty × price, canonical rounding)', () {
    test('exact multiples', () {
      // 2.5 kg @ ₹40.00/kg = ₹100.00
      expect(lineAmountPaise(Quantity.parse('2.5'), 4000), 10000);
    });

    test('rounds half away from zero', () {
      // 0.333 kg @ ₹10.00/kg = 3.33 paise*1000/1000 -> 333 paise? check:
      // qtyMilli=333, price=1000 -> 333000/1000 = 333 paise exactly.
      expect(lineAmountPaise(Quantity.parse('0.333'), 1000), 333);
      // 1.005 units @ ₹1.00 -> 1005 * 100 / 1000 = 100.5 -> 101 paise
      expect(lineAmountPaise(Quantity.parse('1.005'), 100), 101);
    });
  });
}
