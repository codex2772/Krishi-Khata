import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';

import 'support/harness.dart';

void main() {
  late Harness h;

  setUp(() async {
    h = await newHarness(); // composition scheme by default
  });
  tearDown(() async => h.close());

  /// A non-subsidised product with 100 kg on hand in one batch.
  Future<({String productId, String batchId})> seedStocked({
    int gstRateBp = 500,
    bool subsidized = false,
  }) async {
    final pid = await h.products.create(ProductDraft(
      name: 'Sulphur Dust',
      category: 'pesticide',
      gstRateBp: gstRateBp,
      unit: 'kg',
      salePricePaise: 60000,
      isSubsidizedFertilizer: subsidized,
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        expiryDate: '2027-01-01',
        qtyMilli: 100000, // 100 kg
        purchasePricePaise: 50000,
      ),
    ]);
    final batches = await h.batches.forProduct(pid);
    return (productId: pid, batchId: batches.single.batch.id);
  }

  SaleLineInput line(String pid, String batchId,
          {int qtyMilli = 2000, int unitPricePaise = 60000}) =>
      SaleLineInput(
        productId: pid,
        batchId: batchId,
        qtyMilli: qtyMilli, // 2 kg
        unitPricePaise: unitPricePaise, // ₹600/kg → ₹1200 line
        gstRateBp: 500,
      );

  Future<int> ledgerCount(String customerId) async {
    final row = await h.db.customSelect(
      'SELECT COUNT(*) AS n FROM ledger_entries WHERE customer_id = ?',
      variables: [Variable<String>(customerId)],
    ).getSingle();
    return row.read<int>('n');
  }

  test('cash sale: stock-out written, NO ledger entry, GST is zero', () async {
    final s = await seedStocked();
    final result = await h.billing.recordSale(SaleRequest(
      paymentType: PaymentType.cash,
      amountPaidPaise: 120000, // exactly payable
      lines: [line(s.productId, s.batchId)],
    ));

    // Derived stock fell by exactly the sold qty (100 kg − 2 kg = 98 kg).
    expect(await h.db.productStockMilli(s.productId), 98000);
    expect(await h.db.batchStockMilli(s.batchId), 98000);

    // A single sale_out movement of −2 kg tagged to the batch.
    final mv = await h.db.customSelect(
      "SELECT type, qty_delta_milli, batch_id FROM stock_movements "
      "WHERE source_id = ? AND type = 'sale_out'",
      variables: [Variable<String>(result.saleId)],
    ).get();
    expect(mv.length, 1);
    expect(mv.single.read<int>('qty_delta_milli'), -2000);
    expect(mv.single.read<String?>('batch_id'), s.batchId);

    // Cash → nothing on khata. Composition → no GST on the sale row.
    expect(result.creditPaise, 0);
    final sale = await h.db.customSelect(
      'SELECT gst_paise, payable_paise FROM sales WHERE id = ?',
      variables: [Variable<String>(result.saleId)],
    ).getSingle();
    expect(sale.read<int>('gst_paise'), 0);
    expect(sale.read<int>('payable_paise'), 120000);
    expect(result.bill!.gstPaise, 0);
  });

  test('credit sale: signed DEBIT ledger entry equals the payable', () async {
    final s = await seedStocked();
    final customerId =
        await h.customers.create(const CustomerDraft(name: 'Ram'));

    final result = await h.billing.recordSale(SaleRequest(
      customerId: customerId,
      paymentType: PaymentType.credit,
      amountPaidPaise: 0,
      lines: [line(s.productId, s.batchId)],
    ));

    expect(result.creditPaise, 120000);
    // Outstanding is DERIVED = Σ amount_paise; the debit is positive (§4-5).
    expect(await h.db.customerOutstandingPaise(customerId), 120000);
    final led = await h.db.customSelect(
      'SELECT type, amount_paise, source_type, source_id '
      'FROM ledger_entries WHERE customer_id = ?',
      variables: [Variable<String>(customerId)],
    ).getSingle();
    expect(led.read<String>('type'), 'debit');
    expect(led.read<int>('amount_paise'), 120000); // positive
    expect(led.read<String>('source_type'), 'sale');
    expect(led.read<String?>('source_id'), result.saleId);

    // Stock still went out for a credit sale.
    expect(await h.db.productStockMilli(s.productId), 98000);
  });

  test('split sale: only the unpaid remainder becomes a debit', () async {
    final s = await seedStocked();
    final customerId =
        await h.customers.create(const CustomerDraft(name: 'Sita'));

    final result = await h.billing.recordSale(SaleRequest(
      customerId: customerId,
      paymentType: PaymentType.split,
      amountPaidPaise: 50000, // pays ₹500 of ₹1200
      lines: [line(s.productId, s.batchId)],
    ));

    expect(result.creditPaise, 70000);
    expect(await h.db.customerOutstandingPaise(customerId), 70000);
    expect(await ledgerCount(customerId), 1);
    expect(await h.db.productStockMilli(s.productId), 98000);
  });

  test('subsidised PoS capture writes stock + ledger WITHOUT a Bill of Supply',
      () async {
    final s = await seedStocked(subsidized: true);
    final customerId =
        await h.customers.create(const CustomerDraft(name: 'Govind'));

    final result = await h.billing.recordSubsidizedPosSale(
      productId: s.productId,
      batchId: s.batchId,
      qtyMilli: 5000, // 5 kg
      amountPaise: 135000, // ₹1350 as the govt PoS billed
      posTxnId: 'POS-2026-0001',
      onCredit: true,
      customerId: customerId,
    );

    // No customer document is produced — the PoS already documented it.
    expect(result.isPosCapture, isTrue);
    expect(result.bill, isNull);

    // Same append-only rows as a normal sale: stock-out and a khata debit.
    expect(await h.db.productStockMilli(s.productId), 95000); // 100 − 5 kg
    expect(await h.db.customerOutstandingPaise(customerId), 135000);
    expect(await ledgerCount(customerId), 1);

    // pos_txn_id is stored on the sale; no GST computed.
    final sale = await h.db.customSelect(
      'SELECT pos_txn_id, gst_paise, payable_paise FROM sales WHERE id = ?',
      variables: [Variable<String>(result.saleId)],
    ).getSingle();
    expect(sale.read<String?>('pos_txn_id'), 'POS-2026-0001');
    expect(sale.read<int>('gst_paise'), 0);
    expect(sale.read<int>('payable_paise'), 135000);
  });

  test('cash PoS capture: stock-out, pos_txn_id stored, no khata debit',
      () async {
    final s = await seedStocked(subsidized: true);
    final result = await h.billing.recordSubsidizedPosSale(
      productId: s.productId,
      qtyMilli: 5000,
      amountPaise: 135000,
      posTxnId: 'POS-CASH-9',
      onCredit: false,
    );
    expect(result.bill, isNull);
    expect(result.creditPaise, 0);
    expect(await h.db.productStockMilli(s.productId), 95000);
    final n = await h.db
        .customSelect('SELECT COUNT(*) AS n FROM ledger_entries')
        .getSingle();
    expect(n.read<int>('n'), 0);
  });

  test('append-only guard still rejects UPDATE/DELETE after a sale', () async {
    final s = await seedStocked();
    final customerId =
        await h.customers.create(const CustomerDraft(name: 'Hari'));
    await h.billing.recordSale(SaleRequest(
      customerId: customerId,
      paymentType: PaymentType.credit,
      amountPaidPaise: 0,
      lines: [line(s.productId, s.batchId)],
    ));

    await expectLater(
      h.db.customUpdate('UPDATE stock_movements SET qty_delta_milli = 0'),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      h.db.customUpdate('DELETE FROM stock_movements'),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      h.db.customUpdate("UPDATE ledger_entries SET amount_paise = 0"),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      h.db.customUpdate('DELETE FROM ledger_entries'),
      throwsA(isA<StateError>()),
    );

    // History is intact after the refused mutations.
    expect(await h.db.customerOutstandingPaise(customerId), 120000);
    expect(await h.db.productStockMilli(s.productId), 98000);
  });

  test('invoice numbers are unique and follow the offline-safe scheme',
      () async {
    final s = await seedStocked();
    final scheme = RegExp(r'^INV-[0-9A-Z]{4}-\d{5}$');

    final seen = <String>{};
    String? last;
    for (var i = 0; i < 5; i++) {
      final r = await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 120000,
        lines: [line(s.productId, s.batchId)],
      ));
      expect(scheme.hasMatch(r.invoiceNo), isTrue,
          reason: '${r.invoiceNo} is not <prefix>-<deviceCode>-<seq>');
      expect(seen.add(r.invoiceNo), isTrue, reason: 'duplicate ${r.invoiceNo}');
      last = r.invoiceNo;
    }
    // Device-local sequence is monotonic: the fifth bill ends in 00005.
    expect(last!.endsWith('00005'), isTrue);
  });

  test('PoS captures do NOT consume BoS invoice numbers; series stays gap-free',
      () async {
    final s = await seedStocked(subsidized: true);
    final bos = RegExp(r'^INV-[0-9A-Z]{4}-\d{5}$');

    Future<String> normalSale() async =>
        (await h.billing.recordSale(SaleRequest(
          paymentType: PaymentType.cash,
          amountPaidPaise: 120000,
          lines: [line(s.productId, s.batchId)],
        )))
            .invoiceNo;

    Future<String> posCapture() async =>
        (await h.billing.recordSubsidizedPosSale(
          productId: s.productId,
          batchId: s.batchId,
          qtyMilli: 5000,
          amountPaise: 135000,
          posTxnId: 'POS-TXN',
          onCredit: false,
        ))
            .invoiceNo;

    // Interleave: sale, capture, sale, capture, sale.
    final n1 = await normalSale();
    final c1 = await posCapture();
    final n2 = await normalSale();
    final c2 = await posCapture();
    final n3 = await normalSale();

    // The Bill-of-Supply series is consecutive with no gap eaten by the captures.
    expect(bos.hasMatch(n1), isTrue);
    expect(n1.endsWith('00001'), isTrue);
    expect(n2.endsWith('00002'), isTrue);
    expect(n3.endsWith('00003'), isTrue);
    String device(String no) => no.split('-')[1];
    expect(device(n1), device(n2));
    expect(device(n2), device(n3));

    // Captures carry a clearly non-BoS marker instead.
    for (final c in [c1, c2]) {
      expect(c.startsWith('POS-'), isTrue);
      expect(bos.hasMatch(c), isFalse);
    }
  });

  test('a credit/split sale without a customer is rejected', () async {
    final s = await seedStocked();
    await expectLater(
      h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(s.productId, s.batchId)],
      )),
      throwsA(isA<ArgumentError>()),
    );
  });
}
