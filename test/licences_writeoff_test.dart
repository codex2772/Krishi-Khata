import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/inventory/domain/inventory.dart';
import 'package:krishi_khata/features/licences/data/licence_repository.dart';
import 'package:krishi_khata/features/licences/domain/licence.dart';
import 'package:krishi_khata/features/reports/domain/reports.dart';

import 'support/harness.dart';

const _today = '2026-07-31';

String inDays(int n) => DateTime.parse(_today)
    .add(Duration(days: n))
    .toIso8601String()
    .substring(0, 10);

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  Future<({String productId, String batchId})> stocked({
    int qtyMilli = 100000,
    bool pesticide = false,
  }) async {
    final pid = await h.products.create(ProductDraft(
      name: pesticide ? 'Sulphur Dust' : 'Urea 45kg',
      category: pesticide
          ? ProductCategory.pesticide
          : ProductCategory.fertilizer,
      gstRateBp: 0,
      unit: 'kg',
      salePricePaise: 60000,
      requiresPesticideLicense: pesticide,
    ));
    await h.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        expiryDate: inDays(30),
        qtyMilli: qtyMilli,
        purchasePricePaise: 50000,
      ),
    ]);
    final batches = await h.batches.forProduct(pid);
    return (productId: pid, batchId: batches.first.batch.id);
  }

  // ---------------------------------------------------------------- write-off

  group('Write-off', () {
    test('leaves derived sellable stock', () async {
      final s = await stocked(); // 100 kg
      expect(await h.db.productStockMilli(s.productId), 100000);

      await h.stock.recordWriteOff(
        productId: s.productId,
        batchId: s.batchId,
        qtyMilli: 25000, // 25 kg expired
        reason: WriteOffReason.expired,
        note: 'past expiry, destroyed',
      );

      expect(await h.db.productStockMilli(s.productId), 75000);
      expect(await h.db.batchStockMilli(s.batchId), 75000);
    });

    test('is an append-only negative movement, not an edit', () async {
      final s = await stocked();
      await h.stock.recordWriteOff(
        productId: s.productId,
        batchId: s.batchId,
        qtyMilli: 10000,
        reason: WriteOffReason.damaged,
      );

      final row = await h.db.customSelect(
        "SELECT type, qty_delta_milli, reason FROM stock_movements "
        "WHERE type = 'write_off'",
      ).getSingle();

      expect(row.read<int>('qty_delta_milli'), -10000,
          reason: 'the movement itself carries the sign');
      expect(row.read<String>('reason'), WriteOffReason.damaged,
          reason: 'the reason is structured, not buried in the note');

      // Two rows total: the purchase in, the write-off out. Nothing was edited.
      final count = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM stock_movements')
          .getSingle();
      expect(count.read<int>('n'), 2);
    });

    test('the append-only guard still refuses to mutate the ledger', () async {
      final s = await stocked();
      await h.stock.recordWriteOff(
        productId: s.productId,
        qtyMilli: 5000,
        reason: WriteOffReason.expired,
      );

      await expectLater(
        h.db.customUpdate(
          "UPDATE stock_movements SET qty_delta_milli = 0 WHERE type = 'write_off'",
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        h.db.customUpdate("DELETE FROM stock_movements WHERE type = 'write_off'"),
        throwsA(isA<StateError>()),
      );
      expect(await h.db.productStockMilli(s.productId), 95000);
    });

    test('rejects a zero/negative quantity and an unknown reason', () async {
      final s = await stocked();
      expect(
        () => h.stock.recordWriteOff(
            productId: s.productId, qtyMilli: 0, reason: WriteOffReason.expired),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => h.stock.recordWriteOff(
            productId: s.productId, qtyMilli: 1000, reason: 'shrinkage'),
        throwsA(isA<ArgumentError>()),
      );
      expect(await h.db.productStockMilli(s.productId), 100000);
    });
  });

  // ------------------------------------------------------------- FCO register

  group('FCO register with write-offs', () {
    test('a write-off appears as an ISSUE, it does not silently vanish',
        () async {
      final s = await stocked(); // 100 kg received today
      await h.stock.recordWriteOff(
        productId: s.productId,
        batchId: s.batchId,
        qtyMilli: 30000,
        reason: WriteOffReason.expired,
      );

      final rows = await h.reports.fcoRegister(DateRange.today());
      final row = rows.single;

      expect(row.receiptsMilli, 100000);
      expect(row.issuesMilli, 30000,
          reason: 'destroyed stock is an issue on the register, like a sale');
      expect(row.closingMilli, 70000);
    });

    test('closing still equals derived on-hand with write-offs present',
        () async {
      final s = await stocked(qtyMilli: 200000);

      // A sale and two write-offs for different reasons.
      await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 1200000,
        lines: [
          SaleLineInput(
            productId: s.productId,
            batchId: s.batchId,
            qtyMilli: 20000,
            unitPricePaise: 60000,
            gstRateBp: 0,
          )
        ],
      ));
      await h.stock.recordWriteOff(
        productId: s.productId,
        batchId: s.batchId,
        qtyMilli: 15000,
        reason: WriteOffReason.expired,
      );
      await h.stock.recordWriteOff(
        productId: s.productId,
        batchId: s.batchId,
        qtyMilli: 5000,
        reason: WriteOffReason.sample,
      );

      final row = (await h.reports.fcoRegister(DateRange.today())).single;

      // 200 in, 20 sold, 15 expired, 5 sampled ⇒ 160 left.
      expect(row.receiptsMilli, 200000);
      expect(row.issuesMilli, 40000);
      expect(row.closingMilli, 160000);
      // The identity that makes the register trustworthy.
      expect(row.closingMilli, await h.db.productStockMilli(s.productId),
          reason: 'the statutory closing balance IS the derived stock');
    });

    test('a write-off before the period is an opening balance, not an issue',
        () async {
      // Every date here is explicit: this test asserts behaviour ACROSS a
      // period boundary, so it must not depend on what today happens to be.
      final pid = await h.products.create(const ProductDraft(
        name: 'Urea 45kg',
        category: ProductCategory.fertilizer,
        gstRateBp: 0,
        unit: 'kg',
        salePricePaise: 60000,
      ));
      await h.stock.recordStockIn(purchaseDate: '2026-05-01', lines: [
        StockInLine(
          productId: pid,
          batchNumber: 'B-1',
          qtyMilli: 100000,
          purchasePricePaise: 50000,
        ),
      ]);
      final batches = await h.batches.forProduct(pid);
      final s = (productId: pid, batchId: batches.first.batch.id);

      await h.stock.recordWriteOff(
        productId: s.productId,
        batchId: s.batchId,
        qtyMilli: 40000,
        reason: WriteOffReason.damaged,
        date: '2026-06-15',
      );

      final july = await h.reports
          .fcoRegister(const DateRange(from: '2026-07-01', to: '2026-07-31'));
      final row = july.single;

      expect(row.issuesMilli, 0, reason: 'the June write-off is outside July');
      expect(row.receiptsMilli, 0, reason: 'the May purchase is outside July');
      expect(row.openingMilli, 60000,
          reason: '100 kg in (May) less 40 kg written off (June)');
      expect(row.closingMilli, await h.db.productStockMilli(s.productId));
    });
  });

  // ----------------------------------------------------------------- licences

  group('Licence expiry urgency', () {
    test('escalates through 60 / 30 / 7 / expired', () {
      expect(licenceUrgency(inDays(90), asOf: _today), LicenceUrgency.ok);
      expect(licenceUrgency(inDays(61), asOf: _today), LicenceUrgency.ok);
      expect(licenceUrgency(inDays(60), asOf: _today), LicenceUrgency.within60);
      expect(licenceUrgency(inDays(31), asOf: _today), LicenceUrgency.within60);
      expect(licenceUrgency(inDays(30), asOf: _today), LicenceUrgency.within30);
      expect(licenceUrgency(inDays(8), asOf: _today), LicenceUrgency.within30);
      expect(licenceUrgency(inDays(7), asOf: _today), LicenceUrgency.within7);
      expect(licenceUrgency(inDays(1), asOf: _today), LicenceUrgency.within7);
    });

    test('expiring today is still valid; yesterday is expired', () {
      expect(licenceUrgency(_today, asOf: _today), LicenceUrgency.within7,
          reason: 'a licence is valid until the day it expires ends');
      expect(licenceUrgency(inDays(-1), asOf: _today), LicenceUrgency.expired);
      expect(licenceUrgency(inDays(-400), asOf: _today), LicenceUrgency.expired);
    });

    test('a missing or unparseable expiry does not raise a false alarm', () {
      expect(licenceUrgency(null, asOf: _today), LicenceUrgency.ok);
      expect(licenceUrgency('', asOf: _today), LicenceUrgency.ok);
      expect(licenceUrgency('not a date', asOf: _today), LicenceUrgency.ok);
      expect(daysUntilExpiry(null, asOf: _today), isNull);
      expect(daysUntilExpiry(inDays(5), asOf: _today), 5);
      expect(daysUntilExpiry(inDays(-5), asOf: _today), -5);
    });

    test('only non-ok urgencies alert', () {
      expect(isAlerting(LicenceUrgency.ok), isFalse);
      for (final u in [
        LicenceUrgency.within60,
        LicenceUrgency.within30,
        LicenceUrgency.within7,
        LicenceUrgency.expired,
      ]) {
        expect(isAlerting(u), isTrue, reason: '$u');
      }
    });
  });

  group('Licence repository', () {
    test('CRUD over the table that had no feature code', () async {
      final id = await h.licences.create(LicenceDraft(
        type: LicenceType.pesticide,
        number: 'PST/2026/1234',
        issuingAuthority: 'District Agriculture Officer',
        issuedDate: '2026-01-01',
        expiryDate: inDays(45),
      ));

      var all = await h.licences.all();
      expect(all, hasLength(1));
      expect(all.single.issuingAuthority, 'District Agriculture Officer');

      await h.licences.update(
          id,
          LicenceDraft(
            type: LicenceType.pesticide,
            number: 'PST/2026/9999',
            expiryDate: inDays(45),
          ));
      all = await h.licences.all();
      expect(all.single.number, 'PST/2026/9999');

      await h.licences.softDelete(id);
      expect(await h.licences.all(), isEmpty);
    });

    test('alerts list the urgent ones, worst first', () async {
      await h.licences.create(LicenceDraft(
          type: LicenceType.seed, number: 'S1', expiryDate: inDays(200)));
      await h.licences.create(LicenceDraft(
          type: LicenceType.fertilizer, number: 'F1', expiryDate: inDays(45)));
      await h.licences.create(LicenceDraft(
          type: LicenceType.pesticide, number: 'P1', expiryDate: inDays(-3)));

      final alerts = await h.licences.alerts(asOf: _today);

      expect(alerts.map((a) => a.licence.number), ['P1', 'F1'],
          reason: 'expired first, then soonest; the 200-day one is not urgent');
      expect(alerts.first.isExpired, isTrue);
      expect(alerts.first.daysLeft, -3);
    });

    test('a licence with no expiry recorded sorts last and does not alert',
        () async {
      await h.licences
          .create(const LicenceDraft(type: LicenceType.seed, number: 'S1'));
      await h.licences.create(LicenceDraft(
          type: LicenceType.fertilizer, number: 'F1', expiryDate: inDays(10)));

      final statuses = await h.licences.statuses(asOf: _today);
      expect(statuses.last.licence.number, 'S1');
      expect(statuses.last.hasNoExpiry, isTrue);
      expect(await h.licences.alerts(asOf: _today), hasLength(1));
    });
  });

  group('Selling pesticide on a lapsed licence', () {
    test('flags when the pesticide licence has expired', () async {
      await h.licences.create(LicenceDraft(
          type: LicenceType.pesticide, number: 'P1', expiryDate: inDays(-1)));

      expect(await h.licences.pesticideLicenceExpired(asOf: _today), isTrue);
    });

    test('does not flag while it is still valid', () async {
      await h.licences.create(LicenceDraft(
          type: LicenceType.pesticide, number: 'P1', expiryDate: inDays(5)));

      expect(await h.licences.pesticideLicenceExpired(asOf: _today), isFalse);
    });

    test('one valid licence is enough even if an old one has lapsed', () async {
      await h.licences.create(LicenceDraft(
          type: LicenceType.pesticide, number: 'OLD', expiryDate: inDays(-30)));
      await h.licences.create(LicenceDraft(
          type: LicenceType.pesticide, number: 'NEW', expiryDate: inDays(300)));

      expect(await h.licences.pesticideLicenceExpired(asOf: _today), isFalse,
          reason: 'a renewed licence supersedes the lapsed one');
    });

    test('no pesticide licence on file is a data gap, not a proven offence',
        () async {
      expect(await h.licences.pesticideLicenceExpired(asOf: _today), isFalse,
          reason: 'billing must not cry wolf on every sale');
    });

    test('the product flag that drives the warning is readable', () async {
      final s = await stocked(pesticide: true);
      final product = await h.products.getById(s.productId);
      expect(product!.requiresPesticideLicense, isTrue);

      // The sale itself is never blocked — the shopkeeper decides.
      await h.billing.recordSale(SaleRequest(
        paymentType: PaymentType.cash,
        amountPaidPaise: 120000,
        lines: [
          SaleLineInput(
            productId: s.productId,
            batchId: s.batchId,
            qtyMilli: 2000,
            unitPricePaise: 60000,
            gstRateBp: 0,
          )
        ],
      ));
      expect(await h.db.productStockMilli(s.productId), 98000);
    });
  });

  group('Licences never touch the ledgers', () {
    test('licence writes leave khata and stock untouched', () async {
      final s = await stocked();
      final stockBefore = await h.db.productStockMilli(s.productId);
      final movements = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM stock_movements')
          .getSingle();

      await h.licences.create(LicenceDraft(
          type: LicenceType.pesticide, number: 'P1', expiryDate: inDays(10)));

      expect(await h.db.productStockMilli(s.productId), stockBefore);
      final after = await h.db
          .customSelect('SELECT COUNT(*) AS n FROM stock_movements')
          .getSingle();
      expect(after.read<int>('n'), movements.read<int>('n'));

      final ledger = await h.db.customSelect(
        'SELECT COUNT(*) AS n FROM ledger_entries WHERE store_id = ?',
        variables: [Variable<String>(h.storeId)],
      ).getSingle();
      expect(ledger.read<int>('n'), 0);
    });
  });
}
