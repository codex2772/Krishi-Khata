import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';
import 'package:krishi_khata/features/suppliers/domain/supplier_ledger.dart';

import 'support/harness.dart';

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  Future<String> newSupplier([String name = 'Agro Distributors']) =>
      h.suppliers.create(SupplierDraft(name: name, phone: '9876500000'));

  Future<String> newProduct() => h.products.create(const ProductDraft(
        name: 'Urea 45kg',
        category: 'fertilizer',
        gstRateBp: 0,
        unit: 'kg',
        salePricePaise: 60000,
      ));

  StockInLine line({int qtyMilli = 100000, int pricePaise = 50000}) =>
      StockInLine(
        productId: '',
        batchNumber: 'B-1',
        qtyMilli: qtyMilli,
        purchasePricePaise: pricePaise,
      );

  Future<int> ledgerCount(String table) async {
    final row =
        await h.db.customSelect('SELECT COUNT(*) AS n FROM $table').getSingle();
    return row.read<int>('n');
  }

  group('Supplier master', () {
    test('create, update and soft-delete a supplier', () async {
      final id = await h.suppliers.create(const SupplierDraft(
        name: 'Agro Distributors',
        phone: '9876500000',
        gstin: '27ABCDE1234F1Z5',
      ));

      var s = await h.suppliers.byId(id);
      expect(s!.name, 'Agro Distributors');
      expect(s.gstin, '27ABCDE1234F1Z5');

      await h.suppliers
          .update(id, const SupplierDraft(name: 'Agro Distributors Pvt Ltd'));
      s = await h.suppliers.byId(id);
      expect(s!.name, 'Agro Distributors Pvt Ltd');

      await h.suppliers.softDelete(id);
      expect(await h.suppliers.all(), isEmpty,
          reason: 'soft-deleted suppliers are filtered out (CLAUDE.md §6)');
      expect(await h.suppliers.byId(id), isNotNull,
          reason: 'the row itself is kept, only hidden');
    });
  });

  group('Derived payable', () {
    test('is Σ purchase debits − payment credits, never stored', () async {
      final sid = await newSupplier();
      final pid = await newProduct();

      // ₹5,000 of stock, nothing paid → the shop owes ₹5,000.
      await h.stock.recordStockIn(
        supplierId: sid,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line().copyWithProduct(pid)],
      );
      expect(await h.db.supplierPayablePaise(sid), 5000000);

      // Pay ₹2,000 → owes ₹3,000.
      await h.supplierPayments
          .recordPayment(supplierId: sid, amountPaise: 200000, method: 'upi');
      expect(await h.db.supplierPayablePaise(sid), 4800000);

      // An opening payable adds to it.
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 100000);
      expect(await h.db.supplierPayablePaise(sid), 4900000);
    });

    test('a part-paid purchase only owes the remainder', () async {
      final sid = await newSupplier();
      final pid = await newProduct();

      await h.stock.recordStockIn(
        supplierId: sid,
        paymentType: PaymentType.split,
        amountPaidPaise: 1500000, // paid ₹15,000 of ₹50,000
        lines: [line().copyWithProduct(pid)],
      );

      expect(await h.db.supplierPayablePaise(sid), 3500000);
    });

    test('a fully-paid purchase creates no payable at all', () async {
      final sid = await newSupplier();
      final pid = await newProduct();

      await h.stock.recordStockIn(
        supplierId: sid,
        lines: [line().copyWithProduct(pid)],
      );

      expect(await h.db.supplierPayablePaise(sid), 0);
      expect(await ledgerCount('supplier_ledger_entries'), 0,
          reason: 'cash purchases must not clutter the payables ledger');
    });

    test('a purchase on credit without a supplier is rejected', () async {
      final pid = await newProduct();
      await expectLater(
        h.stock.recordStockIn(
          paymentType: PaymentType.credit,
          amountPaidPaise: 0,
          lines: [line().copyWithProduct(pid)],
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(await ledgerCount('supplier_ledger_entries'), 0);
      expect(await ledgerCount('purchases'), 0,
          reason: 'the whole transaction must roll back');
    });

    test('the supplier list is sorted by payable, biggest first', () async {
      final small = await newSupplier('Small Traders');
      final big = await newSupplier('Big Agro');
      final pid = await newProduct();

      await h.stock.recordStockIn(
        supplierId: small,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(qtyMilli: 10000).copyWithProduct(pid)],
      );
      await h.stock.recordStockIn(
        supplierId: big,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line(qtyMilli: 200000).copyWithProduct(pid)],
      );

      final list = await h.suppliers.watchByPayable().first;
      expect(list.first.supplier.name, 'Big Agro');
      expect(list.last.supplier.name, 'Small Traders');
      expect(list.first.payablePaise, greaterThan(list.last.payablePaise));
    });
  });

  group('Supplier statement', () {
    test('a credit purchase appears with a running balance', () async {
      final sid = await newSupplier();
      final pid = await newProduct();

      await h.stock.recordStockIn(
        supplierId: sid,
        supplierInvoiceNo: 'INV-77',
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line().copyWithProduct(pid)],
      );
      await h.supplierPayments.recordPayment(
          supplierId: sid, amountPaise: 500000, method: 'cheque');

      final rows = await h.supplierLedger.watchStatement(sid).first;

      expect(rows, hasLength(2));
      expect(rows.first.entry.type, SupplierLedgerType.purchase);
      expect(rows.first.entry.amountPaise, 5000000);
      expect(rows.first.entry.note, 'INV-77',
          reason: 'the invoice number should be traceable on the entry');
      expect(rows.first.runningBalancePaise, 5000000);

      expect(rows.last.entry.type, SupplierLedgerType.payment);
      expect(rows.last.entry.amountPaise, -500000);
      expect(rows.last.runningBalancePaise, 4500000,
          reason: 'the statement must end at the current payable');
      expect(
          rows.last.runningBalancePaise, await h.db.supplierPayablePaise(sid));
    });

    test('a reversal corrects without mutating the original', () async {
      final sid = await newSupplier();
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 300000);

      final before = await h.supplierLedger.watchStatement(sid).first;
      final mistake = before.single.entry;

      await h.supplierLedger.recordReversal(mistake, note: 'entered twice');

      final after = await h.supplierLedger.watchStatement(sid).first;
      expect(after, hasLength(2), reason: 'a correction is a NEW row');
      expect(after.first.entry.amountPaise, mistake.amountPaise,
          reason: 'the original entry is untouched');
      expect(after.last.entry.amountPaise, -300000);
      expect(after.last.entry.sourceId, mistake.id,
          reason: 'the correction points at what it reversed');
      expect(after.last.runningBalancePaise, 0);
      expect(await h.db.supplierPayablePaise(sid), 0);
    });

    test('the append-only guard rejects UPDATE and DELETE', () async {
      final sid = await newSupplier();
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 100000);

      await expectLater(
        h.db.customUpdate(
          'UPDATE supplier_ledger_entries SET amount_paise = 1 WHERE supplier_id = ?',
          variables: [Variable<String>(sid)],
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        h.db.customUpdate(
          'DELETE FROM supplier_ledger_entries WHERE supplier_id = ?',
          variables: [Variable<String>(sid)],
        ),
        throwsA(isA<StateError>()),
      );
      expect(await h.db.supplierPayablePaise(sid), 100000);
    });

    test('an opening payable must be positive, a zero adjustment is rejected',
        () async {
      final sid = await newSupplier();
      expect(
        () =>
            h.supplierLedger.recordOpeningFor(supplierId: sid, amountPaise: 0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () =>
            h.supplierLedger.recordAdjustment(supplierId: sid, amountPaise: 0),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('The two ledgers are isolated', () {
    test('supplier entries do NOT affect khata outstanding', () async {
      final customer =
          await h.customers.create(const CustomerDraft(name: 'Ramesh'));
      final sid = await newSupplier();
      final pid = await newProduct();

      // Stock in on credit — a big payable, and stock to sell.
      await h.stock.recordStockIn(
        supplierId: sid,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [line().copyWithProduct(pid)],
      );
      final batches = await h.batches.forProduct(pid);

      // One credit sale to the farmer: ₹1,200.
      await h.billing.recordSale(SaleRequest(
        customerId: customer,
        paymentType: PaymentType.credit,
        amountPaidPaise: 0,
        lines: [
          SaleLineInput(
            productId: pid,
            batchId: batches.first.batch.id,
            qtyMilli: 2000,
            unitPricePaise: 60000,
            gstRateBp: 0,
          )
        ],
      ));

      // Receivable and payable are both large, and completely independent.
      expect(await h.db.customerOutstandingPaise(customer), 120000);
      expect(await h.db.supplierPayablePaise(sid), 5000000);

      // The dashboard's "owed to me" must not have moved.
      final totalOutstanding =
          await h.db.watchTotalOutstandingPaise(h.storeId).first;
      expect(totalOutstanding, 120000,
          reason: 'total udhaar must count ONLY khata rows');

      final totalPayable = await h.db.watchTotalPayablePaise(h.storeId).first;
      expect(totalPayable, 5000000);
    });

    test('paying a supplier leaves every khata balance untouched', () async {
      final customer =
          await h.customers.create(const CustomerDraft(name: 'Ramesh'));
      final sid = await newSupplier();
      await h.ledger
          .recordOpeningFor(customerId: customer, amountPaise: 250000);

      final khataBefore = await h.db.customerOutstandingPaise(customer);
      final khataRowsBefore = await ledgerCount('ledger_entries');

      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 900000);
      await h.supplierPayments
          .recordPayment(supplierId: sid, amountPaise: 400000, method: 'bank');

      expect(await h.db.customerOutstandingPaise(customer), khataBefore);
      expect(await ledgerCount('ledger_entries'), khataRowsBefore,
          reason: 'nothing supplier-side may write to the khata ledger');
      expect(await h.db.supplierPayablePaise(sid), 500000);
    });

    test('the two ledgers are physically different tables', () async {
      final customer =
          await h.customers.create(const CustomerDraft(name: 'Ramesh'));
      final sid = await newSupplier();
      await h.ledger
          .recordOpeningFor(customerId: customer, amountPaise: 100000);
      await h.supplierLedger
          .recordOpeningFor(supplierId: sid, amountPaise: 700000);

      // The structural guarantee behind DECISIONS.md §17: a khata query cannot
      // see supplier rows because they are not in the table it reads.
      expect(await ledgerCount('ledger_entries'), 1);
      expect(await ledgerCount('supplier_ledger_entries'), 1);

      final khataRow = await h.db
          .customSelect('SELECT customer_id FROM ledger_entries')
          .getSingle();
      expect(khataRow.read<String>('customer_id'), customer);
    });
  });
}

/// Small convenience so the tests can express "this line, for that product"
/// without repeating the whole [StockInLine].
extension on StockInLine {
  StockInLine copyWithProduct(String productId) => StockInLine(
        productId: productId,
        batchNumber: batchNumber,
        mfgDate: mfgDate,
        expiryDate: expiryDate,
        qtyMilli: qtyMilli,
        purchasePricePaise: purchasePricePaise,
        gstRateBp: gstRateBp,
      );
}
