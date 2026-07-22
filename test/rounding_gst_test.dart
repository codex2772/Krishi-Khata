import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/money/gst.dart';
import 'package:krishi_khata/core/money/rounding.dart';

void main() {
  group('Rounding.divRound (half away from zero)', () {
    test('positive', () {
      expect(Rounding.divRound(1005, 10), 101); // 100.5 -> 101
      expect(Rounding.divRound(1004, 10), 100); // 100.4 -> 100
    });
    test('negative', () {
      expect(Rounding.divRound(-1005, 10), -101);
      expect(Rounding.divRound(-1004, 10), -100);
    });
  });

  group('Bill round-off to whole rupee', () {
    test('rounds down when fraction below half', () {
      final r = Rounding.billRoundOff(12345); // ₹123.45 -> ₹123.00
      expect(r.payablePaise, 12300);
      expect(r.roundOffPaise, -45);
    });
    test('rounds up past half', () {
      final r = Rounding.billRoundOff(12355); // ₹123.55 -> ₹124.00
      expect(r.payablePaise, 12400);
      expect(r.roundOffPaise, 45);
    });
    test('identity holds: payable == grand + roundOff', () {
      for (final grand in [1, 49, 50, 51, 99, 100, 12345, 999999]) {
        final r = Rounding.billRoundOff(grand);
        expect(r.payablePaise, grand + r.roundOffPaise);
        expect(r.payablePaise % 100, 0); // whole rupees
      }
    });
  });

  group('GST line (exclusive, basis points)', () {
    test('5% on ₹100.00', () {
      final t = GstLineTax.exclusive(taxablePaise: 10000, rateBp: 500);
      expect(t.gstPaise, 500);
      expect(t.cgstPaise + t.sgstPaise, t.gstPaise);
      expect(t.cgstPaise, 250);
      expect(t.totalPaise, 10500);
    });

    test('odd-paise GST splits so halves sum exactly', () {
      // 18% on ₹0.05 = 0.009 -> 1 paise; cgst=1, sgst=0? divRound(1,2)=1 (0.5->1)
      final t = GstLineTax.exclusive(taxablePaise: 5, rateBp: 1800);
      expect(t.gstPaise, 1); // 0.9 paise -> 1
      expect(t.cgstPaise + t.sgstPaise, t.gstPaise);
    });
  });

  group('BillTotals invariant: subtotal + gst + roundOff == payable', () {
    test('multi-line bill reconciles exactly', () {
      final lines = [
        GstLineTax.exclusive(taxablePaise: 24999, rateBp: 500), // ₹249.99 @5%
        GstLineTax.exclusive(taxablePaise: 13337, rateBp: 1200), // ₹133.37 @12%
        GstLineTax.exclusive(taxablePaise: 5000, rateBp: 1800), // ₹50.00 @18%
      ];
      final b = BillTotals.fromLines(lines);
      expect(b.subtotalPaise + b.gstPaise + b.roundOffPaise, b.payablePaise);
      expect(b.payablePaise % 100, 0);
    });
  });
}
