import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/billing/output/bill_of_supply.dart';
import 'package:krishi_khata/features/billing/output/escpos.dart';
import 'package:krishi_khata/features/billing/output/whatsapp_share.dart';

const _labels = BillLabels(
  titleComposition: 'BILL OF SUPPLY',
  titleRegular: 'TAX INVOICE',
  dealerDeclaration:
      'Composition taxable person — not eligible to collect tax on supplies.',
  billNo: 'Bill no',
  date: 'Date',
  customer: 'Customer',
  phone: 'Phone',
  item: 'Item',
  qty: 'Qty',
  rate: 'Rate',
  amount: 'Amount',
  subtotal: 'Subtotal',
  roundOff: 'Round off',
  total: 'Total',
  paid: 'Paid',
  balance: 'Balance (khata)',
  thankYou: 'Thank you!',
);

BillOfSupply _compositionBill({int paid = 150000}) => BillOfSupply(
      scheme: GstScheme.composition,
      storeName: 'Green Krishi Kendra',
      storeAddress: 'Main Road, Village X',
      fcoLicense: 'FCO/123',
      invoiceNo: 'INV-AB12-00007',
      saleDate: '2026-07-22',
      customerName: 'Ram Kumar',
      customerPhone: '9876500000',
      customerVillage: 'Rampur',
      lines: const [
        BillLine(
            name: 'Sulphur Dust',
            unit: 'kg',
            qtyMilli: 2500,
            unitPricePaise: 60000,
            amountPaise: 150000),
      ],
      subtotalPaise: 150000,
      gstPaise: 0,
      roundOffPaise: 0,
      payablePaise: 150000,
      paymentType: PaymentType.split,
      amountPaidPaise: paid,
      balancePaise: 150000 - paid,
    );

bool _mentionsGst(String s) {
  final t = s.toLowerCase();
  return t.contains('gst') || t.contains('cgst') || t.contains('sgst');
}

void main() {
  test('composition Bill of Supply renders with NO GST/CGST/SGST anywhere', () {
    final text = renderReceiptText(_compositionBill(), _labels);

    expect(_mentionsGst(text), isFalse,
        reason: 'a composition bill must never surface GST:\n$text');
    // The document is a BILL OF SUPPLY, never a Tax Invoice.
    expect(text, contains('BILL OF SUPPLY'));
    expect(text, isNot(contains('TAX INVOICE')));
    // It shows the line and the total, in ASCII-safe "Rs".
    expect(text, contains('Sulphur Dust'));
    expect(text, contains('Rs 1,500.00'));
    // The statutory composition declaration is present. It mentions "tax" (the
    // legal wording) but never "GST" — asserted on single words so the receipt's
    // line-wrapping can't break the match.
    expect(text, contains('Composition'));
    expect(text.toLowerCase(), contains('tax'));
  });

  test('ESC/POS thermal bytes also contain no GST tokens', () {
    final bytes = EscPos.encodeBillOfSupply(_compositionBill(), _labels);
    // Decode the printable text back out of the byte stream.
    final decoded = String.fromCharCodes(bytes.where((b) => b >= 0x20));
    expect(_mentionsGst(decoded), isFalse);
    expect(decoded, contains('BILL OF SUPPLY'));
    // Starts with ESC @ (init) and ends with GS V 0 (full cut).
    expect(bytes.take(2), [0x1B, 0x40]);
    expect(bytes.sublist(bytes.length - 3), [0x1D, 0x56, 0x00]);
  });

  test('outstanding balance shows only when part of the bill is on credit', () {
    expect(renderReceiptText(_compositionBill(paid: 150000), _labels),
        isNot(contains('Balance (khata)')));
    expect(renderReceiptText(_compositionBill(paid: 50000), _labels),
        contains('Balance (khata)'));
  });

  test('WhatsApp share is a wa.me deep-link pre-filled with the bill text', () {
    final uri = WhatsAppShare.forBill(_compositionBill(), _labels);
    expect(uri.scheme, 'https');
    expect(uri.host, 'wa.me');
    expect(uri.path, '/9876500000'); // customer phone, digits only
    expect(Uri.decodeComponent(uri.query), contains('BILL OF SUPPLY'));
    expect(_mentionsGst(Uri.decodeComponent(uri.query)), isFalse);
  });

  test('regular scheme renders a Tax Invoice title (future scheme branch)', () {
    const regular = BillOfSupply(
      scheme: GstScheme.regular,
      storeName: 'S',
      invoiceNo: 'INV-AB12-00001',
      saleDate: '2026-07-22',
      lines: [
        BillLine(
            name: 'Item',
            unit: 'kg',
            qtyMilli: 1000,
            unitPricePaise: 10000,
            amountPaise: 10500),
      ],
      subtotalPaise: 10000,
      gstPaise: 500,
      roundOffPaise: 0,
      payablePaise: 10500,
      paymentType: PaymentType.cash,
      amountPaidPaise: 10500,
      balancePaise: 0,
    );
    expect(renderReceiptText(regular, _labels), contains('TAX INVOICE'));
  });
}
