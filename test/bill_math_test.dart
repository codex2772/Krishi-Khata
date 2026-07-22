import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';

SaleLineInput _line({
  required int qtyMilli,
  required int unitPricePaise,
  int gstRateBp = 500,
}) =>
    SaleLineInput(
      productId: 'p1',
      qtyMilli: qtyMilli,
      unitPricePaise: unitPricePaise,
      gstRateBp: gstRateBp,
    );

void main() {
  group('computeBill — composition (Bill of Supply)', () {
    test('charges NO GST; line amount is just qty × rate', () {
      // 2.5 kg @ ₹600.00/kg = ₹1500.00, GST-inclusive → no tax added.
      final bill = computeBill(
        scheme: GstScheme.composition,
        lines: [_line(qtyMilli: 2500, unitPricePaise: 60000, gstRateBp: 500)],
      );
      expect(bill.gstPaise, 0);
      expect(bill.lines.single.gstPaise, 0);
      expect(bill.lines.single.taxablePaise, 150000);
      expect(bill.lines.single.lineTotalPaise, 150000);
      expect(bill.subtotalPaise, 150000);
      expect(bill.payablePaise, 150000);
    });

    test('applies the whole-rupee round-off; invariant holds', () {
      // 1 kg @ ₹99.50 = ₹99.50 → rounds to ₹100.00, round-off +₹0.50.
      final bill = computeBill(
        scheme: GstScheme.composition,
        lines: [_line(qtyMilli: 1000, unitPricePaise: 9950)],
      );
      expect(bill.subtotalPaise, 9950);
      expect(bill.gstPaise, 0);
      expect(bill.roundOffPaise, 50);
      expect(bill.payablePaise, 10000);
      // subtotal + gst + roundOff == payable, always (CLAUDE.md §3).
      expect(bill.subtotalPaise + bill.gstPaise + bill.roundOffPaise,
          bill.payablePaise);
    });

    test('multi-line bill sums exactly with no float drift', () {
      final bill = computeBill(
        scheme: GstScheme.composition,
        lines: [
          _line(qtyMilli: 2500, unitPricePaise: 60000), // ₹1500.00
          _line(qtyMilli: 1250, unitPricePaise: 12345), // ₹154.3125 → ₹154.31
        ],
      );
      // line 2: round(1250 * 12345 / 1000) = round(15431.25) = 15431 paise.
      expect(bill.lines[1].taxablePaise, 15431);
      expect(bill.subtotalPaise, 150000 + 15431);
      expect(bill.gstPaise, 0);
      expect(bill.subtotalPaise + bill.gstPaise + bill.roundOffPaise,
          bill.payablePaise);
      expect(bill.payablePaise % 100, 0); // whole rupees
    });
  });

  group('computeBill — regular (Tax Invoice, future scheme)', () {
    test('adds GST on top so the scheme branch is proven to exist', () {
      // 1 kg @ ₹100.00 + 5% = ₹105.00.
      final bill = computeBill(
        scheme: GstScheme.regular,
        lines: [_line(qtyMilli: 1000, unitPricePaise: 10000, gstRateBp: 500)],
      );
      expect(bill.gstPaise, 500);
      expect(bill.subtotalPaise, 10000);
      expect(bill.subtotalPaise + bill.gstPaise + bill.roundOffPaise,
          bill.payablePaise);
      expect(bill.payablePaise, 10500);
    });
  });
}
