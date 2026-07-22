import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/billing/domain/bill_math.dart';
import 'package:krishi_khata/features/billing/domain/billing.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/khata/data/ledger_repository.dart';
import 'package:krishi_khata/features/khata/domain/khata.dart';

import 'support/harness.dart';

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  Future<String> aCustomer([String name = 'Ram']) =>
      h.customers.create(CustomerDraft(name: name));

  Future<String> aProduct() => h.products.create(const ProductDraft(
        name: 'Sulphur Dust',
        category: 'pesticide',
        gstRateBp: 500,
        unit: 'kg',
      ));

  /// A credit sale that puts a +amount debit on the customer's khata.
  Future<String> creditSale(String customerId, String productId,
      {int qtyMilli = 1000, int unitPricePaise = 120000, String? date}) async {
    final r = await h.billing.recordSale(SaleRequest(
      customerId: customerId,
      paymentType: PaymentType.credit,
      amountPaidPaise: 0,
      saleDate: date,
      lines: [
        SaleLineInput(
          productId: productId,
          qtyMilli: qtyMilli,
          unitPricePaise: unitPricePaise,
          gstRateBp: 500,
        ),
      ],
    ));
    return r.saleId;
  }

  test('outstanding & running balance are DERIVED across opening + debit + '
      'credit', () async {
    final cid = await aCustomer();
    final pid = await aProduct();

    await h.ledger.recordOpeningFor(
        customerId: cid, amountPaise: 100000, date: '2026-07-01'); // +₹1000
    await creditSale(cid, pid, date: '2026-07-10'); // +₹1200 debit
    await h.payments.recordPayment(
        customerId: cid,
        amountPaise: 50000,
        method: PaymentMethod.cash,
        date: '2026-07-20'); // −₹500

    // Outstanding = Σ signed ledger = 100000 + 120000 − 50000.
    expect(await h.db.customerOutstandingPaise(cid), 170000);

    // Statement reads oldest-first with a correct running balance.
    final rows = await h.ledger.watchStatement(cid).first;
    expect(rows.map((r) => r.entry.type).toList(),
        ['opening', 'debit', 'credit']);
    expect(rows.map((r) => r.runningBalancePaise).toList(),
        [100000, 220000, 170000]);
    // The last running balance equals the derived outstanding.
    expect(rows.last.runningBalancePaise, 170000);
  });

  test('no stored balance column exists on customers (balance is derived)',
      () async {
    final forbidden = RegExp(r'(balance|outstanding|owed|udhaar|due)');
    final cols = await h.db
        .customSelect("SELECT name FROM pragma_table_info('customers')")
        .get();
    for (final c in cols) {
      final name = c.read<String>('name');
      expect(forbidden.hasMatch(name), isFalse,
          reason: 'customers.$name looks like a stored balance — outstanding '
              'must be DERIVED from ledger_entries (CLAUDE.md §4-5)');
    }
  });

  test('a payment writes a signed credit entry and reduces outstanding exactly',
      () async {
    final cid = await aCustomer();
    await h.ledger.recordOpeningFor(customerId: cid, amountPaise: 90000);
    expect(await h.db.customerOutstandingPaise(cid), 90000);

    await h.payments.recordPayment(
        customerId: cid, amountPaise: 30000, method: PaymentMethod.upi);

    // Reduced by exactly the payment.
    expect(await h.db.customerOutstandingPaise(cid), 60000);

    final credit = await h.db.customSelect(
      "SELECT type, amount_paise, source_type FROM ledger_entries "
      "WHERE customer_id = ? AND type = 'credit'",
      variables: [Variable<String>(cid)],
    ).getSingle();
    expect(credit.read<String>('type'), 'credit');
    expect(credit.read<int>('amount_paise'), -30000); // negative (signed)
    expect(credit.read<String>('source_type'), 'payment');

    // The payment document was written too.
    final pay = await h.db
        .customSelect(
          'SELECT amount_paise, method FROM payments WHERE customer_id = ?',
          variables: [Variable<String>(cid)],
        )
        .getSingle();
    expect(pay.read<int>('amount_paise'), 30000); // positive on the document
    expect(pay.read<String>('method'), 'upi');
  });

  test('a credit sale from billing shows up in the customer statement',
      () async {
    final cid = await aCustomer();
    final pid = await aProduct();
    final saleId = await creditSale(cid, pid); // +₹1200 debit

    final rows = await h.ledger.watchStatement(cid).first;
    expect(rows.length, 1);
    final e = rows.single.entry;
    expect(e.type, 'debit');
    expect(e.sourceType, 'sale');
    expect(e.sourceId, saleId);
    expect(e.amountPaise, 120000);
    expect(await h.db.customerOutstandingPaise(cid), 120000);
  });

  test('append-only guard still rejects UPDATE/DELETE on ledger_entries',
      () async {
    final cid = await aCustomer();
    await h.ledger.recordOpeningFor(customerId: cid, amountPaise: 50000);

    await expectLater(
      h.db.customUpdate('UPDATE ledger_entries SET amount_paise = 0'),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      h.db.customUpdate('DELETE FROM ledger_entries'),
      throwsA(isA<StateError>()),
    );
    // History intact.
    expect(await h.db.customerOutstandingPaise(cid), 50000);
  });

  test('a reversing entry corrects a mistaken charge without mutating the '
      'original row', () async {
    final cid = await aCustomer();
    final pid = await aProduct();
    await creditSale(cid, pid); // mistaken +₹1200 charge
    expect(await h.db.customerOutstandingPaise(cid), 120000);

    // Grab the original debit entry.
    final before = await h.ledger.watchStatement(cid).first;
    final original = before.single.entry;

    // Correct it by APPENDING a reversal — never editing/deleting.
    await h.ledger.recordReversal(original, note: 'wrong customer');

    // Outstanding is back to zero; the correction cancels the charge.
    expect(await h.db.customerOutstandingPaise(cid), 0);

    final after = await h.ledger.watchStatement(cid).first;
    expect(after.length, 2); // original + reversal, both present

    // The ORIGINAL row is byte-for-byte unchanged.
    final untouched = await h.db.customSelect(
      'SELECT type, amount_paise, note FROM ledger_entries WHERE id = ?',
      variables: [Variable<String>(original.id)],
    ).getSingle();
    expect(untouched.read<String>('type'), 'debit');
    expect(untouched.read<int>('amount_paise'), 120000);
    expect(untouched.read<String?>('note'), isNull);

    // The reversal is a NEW adjustment of the opposite sign, pointing back.
    final reversal = after.last.entry;
    expect(reversal.type, 'adjustment');
    expect(reversal.amountPaise, -120000);
    expect(reversal.sourceId, original.id);
  });

  test('bulk opening balances create customers + opening entries atomically',
      () async {
    await h.ledger.recordOpeningBalances(const [
      OpeningBalanceDraft(name: 'Asha', village: 'Rampur', amountPaise: 150000),
      OpeningBalanceDraft(name: 'Bhola', amountPaise: 42500),
    ]);

    final list = await h.khata.watchByOutstanding().first;
    expect(list.map((r) => r.customer.name).toList(), ['Asha', 'Bhola']);
    expect(list.map((r) => r.outstandingPaise).toList(), [150000, 42500]);

    // Each is an `opening` ledger entry, positive per the CHECK constraint.
    final openings = await h.db
        .customSelect("SELECT type, amount_paise FROM ledger_entries "
            "WHERE type = 'opening' ORDER BY amount_paise DESC")
        .get();
    expect(openings.map((r) => r.read<int>('amount_paise')).toList(),
        [150000, 42500]);

    // A zero/negative opening is rejected (opening must be > 0).
    await expectLater(
      h.ledger.recordOpeningBalances(
          const [OpeningBalanceDraft(name: 'X', amountPaise: 0)]),
      throwsA(isA<ArgumentError>()),
    );
  });
}
