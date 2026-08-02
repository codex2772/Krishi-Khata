import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/config/config_service.dart';
import '../../../core/ids/device_code.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/ids/invoice_number_service.dart';
import '../../../core/money/rounding.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../../inventory/domain/inventory.dart';
import '../domain/bill_math.dart';
import '../domain/billing.dart';

/// A request to record a normal (non-subsidised) sale as a Bill of Supply.
class SaleRequest {
  /// Null for a walk-in cash sale. Required when any amount is on credit.
  final String? customerId;
  final String paymentType; // PaymentType.*
  final int amountPaidPaise; // paid now; the rest becomes a khata debit
  final List<SaleLineInput> lines;
  final String? saleDate; // YYYY-MM-DD; defaults to today

  const SaleRequest({
    this.customerId,
    required this.paymentType,
    required this.amountPaidPaise,
    required this.lines,
    this.saleDate,
  });
}

/// The outcome of recording a sale: identifiers, the computed bill, and the
/// khata portion. For a subsidised PoS capture [isPosCapture] is true and
/// [bill] is null — no Bill of Supply is produced (the govt PoS already
/// documented the sale).
class SaleResult {
  final String saleId;
  final String invoiceNo;
  final String? customerId;
  final String paymentType;
  final int amountPaidPaise;

  /// Amount pushed to the customer's khata (`payable − paid`, ≥ 0).
  final int creditPaise;

  /// Present for a Bill of Supply sale; null for a subsidised PoS capture.
  final ComputedBill? bill;

  /// Whole-rupee amount collectable for this sale.
  final int payablePaise;

  final String? posTxnId;
  final bool isPosCapture;

  const SaleResult({
    required this.saleId,
    required this.invoiceNo,
    required this.customerId,
    required this.paymentType,
    required this.amountPaidPaise,
    required this.creditPaise,
    required this.payablePaise,
    required this.bill,
    required this.posTxnId,
    required this.isPosCapture,
  });
}

/// Records sales against the local Drift DB, writing all append-only effects in
/// a single transaction so a bill and its stock/khata rows can never be
/// half-written (CLAUDE.md §4). No dependency on PowerSync being live.
class BillingService {
  BillingService(
    this._db, {
    required this.storeId,
    required this.config,
    this.actor = const SingleUserActor(),
  });

  final AppDatabase _db;
  final String storeId;
  final ConfigService config;

  /// Who is ringing this up. Defaults to [SingleUserActor] so a shop with no
  /// staff configured — and every existing test — behaves exactly as before:
  /// nothing refused, nothing attributed.
  final Actor actor;

  /// GST scheme is read from config, never hardcoded (CLAUDE.md §8).
  Future<String> gstScheme() async =>
      (await config.getString(ConfigKeys.gstScheme)) ?? GstScheme.regular;

  Future<InvoiceNumberService> _invoiceService() async {
    final prefix = (await config.getString(ConfigKeys.invoicePrefix)) ?? 'INV';
    final deviceCode = await ensureDeviceCode(config);
    return InvoiceNumberService(_db, prefix: prefix, deviceCode: deviceCode);
  }

  /// Record a normal sale and produce a Bill of Supply (composition) / Tax
  /// Invoice (regular). Writes, in one transaction: the `sales` doc, a
  /// `sale_items` row per line, a `sale_out` `stock_movements` row per line
  /// (negative qty, tagged to the chosen batch), and — if any amount is on
  /// credit — a signed DEBIT `ledger_entries` row.
  Future<SaleResult> recordSale(SaleRequest req) async {
    requirePermission(actor, Perm.saleRecord);
    if (req.lines.isEmpty) {
      throw ArgumentError('A sale needs at least one line.');
    }
    for (final l in req.lines) {
      if (l.qtyMilli <= 0) throw ArgumentError('Line quantity must be > 0.');
    }

    final scheme = await gstScheme();
    final bill = computeBill(scheme: scheme, lines: req.lines);

    if (req.amountPaidPaise < 0) {
      throw ArgumentError('Amount paid cannot be negative.');
    }
    if (req.amountPaidPaise > bill.payablePaise) {
      throw ArgumentError('Amount paid exceeds the payable amount.');
    }
    final creditPaise = bill.payablePaise - req.amountPaidPaise;
    if (creditPaise > 0 && req.customerId == null) {
      throw ArgumentError('A credit/split sale needs a customer.');
    }

    // Allocate the invoice number before the transaction. A rolled-back sale may
    // leave a gap in the sequence — acceptable: the offline-safe scheme (§10)
    // guarantees uniqueness, not gapless numbering.
    final invoiceNo = await (await _invoiceService()).next();
    final saleId = Ids.newId();
    final date = req.saleDate ?? todayDate();

    await _db.transaction(() async {
      final now = nowIso();

      await _db.into(_db.sales).insert(SalesCompanion.insert(
            id: saleId,
            storeId: storeId,
            invoiceNo: invoiceNo,
            saleDate: date,
            paymentType: req.paymentType,
            subtotalPaise: bill.subtotalPaise,
            gstPaise: bill.gstPaise,
            roundOffPaise: bill.roundOffPaise,
            payablePaise: bill.payablePaise,
            amountPaidPaise: req.amountPaidPaise,
            createdAt: now,
            updatedAt: now,
            customerId: Value(req.customerId),
            staffId: Value(actor.staffId),
          ));

      for (final line in bill.lines) {
        await _db.into(_db.saleItems).insert(SaleItemsCompanion.insert(
              id: Ids.newId(),
              storeId: storeId,
              saleId: saleId,
              productId: line.input.productId,
              qtyMilli: line.qtyMilli,
              unitPricePaise: line.unitPricePaise,
              gstRateBp: line.input.gstRateBp,
              taxablePaise: line.taxablePaise,
              gstPaise: line.gstPaise,
              lineTotalPaise: line.lineTotalPaise,
              createdAt: now,
              updatedAt: now,
              batchId: Value(line.input.batchId),
            ));

        await _appendSaleOut(
          productId: line.input.productId,
          batchId: line.input.batchId,
          qtyMilli: line.qtyMilli,
          saleId: saleId,
          date: date,
        );
      }

      if (creditPaise > 0) {
        await _appendKhataDebit(
          customerId: req.customerId!,
          amountPaise: creditPaise,
          saleId: saleId,
          date: date,
        );
      }
    });

    return SaleResult(
      saleId: saleId,
      invoiceNo: invoiceNo,
      customerId: req.customerId,
      paymentType: req.paymentType,
      amountPaidPaise: req.amountPaidPaise,
      creditPaise: creditPaise,
      payablePaise: bill.payablePaise,
      bill: bill,
      posTxnId: null,
      isPosCapture: false,
    );
  }

  /// Fast-capture a subsidised-fertiliser sale the **govt PoS machine already
  /// billed** (urea/DAP/MOP/NPK). We do NOT re-bill it as a fresh Bill of
  /// Supply — we only record the same append-only effects so stock, khata and
  /// books stay correct: a `sale_out` `stock_movements` row and, if on credit, a
  /// DEBIT `ledger_entries` row. The `pos_txn_id` is stored on the `sales` row
  /// for later DBT reconciliation. No BoS document is generated ([bill] is null).
  Future<SaleResult> recordSubsidizedPosSale({
    required String productId,
    String? batchId,
    required int qtyMilli,
    required int amountPaise,
    String? posTxnId,
    required bool onCredit,
    String? customerId,
    String? saleDate,
  }) async {
    requirePermission(actor, Perm.saleRecord);
    if (qtyMilli <= 0) throw ArgumentError('Quantity must be > 0.');
    if (amountPaise < 0) throw ArgumentError('Amount cannot be negative.');
    if (onCredit && customerId == null) {
      throw ArgumentError('A credit PoS capture needs a customer.');
    }

    final saleId = Ids.newId();
    // Do NOT draw from the Bill-of-Supply invoice counter for a PoS capture: that
    // series must stay gap-free. Tag the row with a clearly non-BoS marker; the
    // govt PoS number lives in pos_txn_id.
    final invoiceNo = posCaptureInvoiceNo(saleId);
    final date = saleDate ?? todayDate();
    final amountPaid = onCredit ? 0 : amountPaise;
    final creditPaise = onCredit ? amountPaise : 0;
    // Best-effort per-unit price for the record; the line total stays exact.
    final unitPricePaise =
        qtyMilli == 0 ? 0 : Rounding.divRound(amountPaise * 1000, qtyMilli);

    await _db.transaction(() async {
      final now = nowIso();

      await _db.into(_db.sales).insert(SalesCompanion.insert(
            id: saleId,
            storeId: storeId,
            invoiceNo: invoiceNo,
            saleDate: date,
            paymentType: onCredit ? PaymentType.credit : PaymentType.cash,
            // Subsidised sale carries no GST document — amounts are as the PoS
            // billed; no tax or round-off is computed here.
            subtotalPaise: amountPaise,
            gstPaise: 0,
            roundOffPaise: 0,
            payablePaise: amountPaise,
            amountPaidPaise: amountPaid,
            createdAt: now,
            updatedAt: now,
            customerId: Value(customerId),
            posTxnId: Value(posTxnId),
            staffId: Value(actor.staffId),
          ));

      await _db.into(_db.saleItems).insert(SaleItemsCompanion.insert(
            id: Ids.newId(),
            storeId: storeId,
            saleId: saleId,
            productId: productId,
            qtyMilli: qtyMilli,
            unitPricePaise: unitPricePaise,
            gstRateBp: 0,
            taxablePaise: amountPaise,
            gstPaise: 0,
            lineTotalPaise: amountPaise,
            createdAt: now,
            updatedAt: now,
            batchId: Value(batchId),
          ));

      await _appendSaleOut(
        productId: productId,
        batchId: batchId,
        qtyMilli: qtyMilli,
        saleId: saleId,
        date: date,
      );

      if (creditPaise > 0) {
        await _appendKhataDebit(
          customerId: customerId!,
          amountPaise: creditPaise,
          saleId: saleId,
          date: date,
        );
      }
    });

    return SaleResult(
      saleId: saleId,
      invoiceNo: invoiceNo,
      customerId: customerId,
      paymentType: onCredit ? PaymentType.credit : PaymentType.cash,
      amountPaidPaise: amountPaid,
      creditPaise: creditPaise,
      payablePaise: amountPaise,
      bill: null, // no Bill of Supply — the PoS already documented this
      posTxnId: posTxnId,
      isPosCapture: true,
    );
  }

  /// Append a `sale_out` stock movement (negative delta, CLAUDE.md §4). Stock is
  /// always DERIVED from these rows — we never write a mutable balance.
  Future<void> _appendSaleOut({
    required String productId,
    String? batchId,
    required int qtyMilli,
    required String saleId,
    required String date,
  }) {
    return _db.into(_db.stockMovements).insert(StockMovementsCompanion.insert(
          id: Ids.newId(),
          storeId: storeId,
          productId: productId,
          movementDate: date,
          type: StockMovementType.saleOut,
          qtyDeltaMilli: -qtyMilli, // stock out
          sourceType: StockSource.sale,
          createdAt: nowIso(),
          batchId: Value(batchId),
          sourceId: Value(saleId),
          staffId: Value(actor.staffId),
        ));
  }

  /// Append a khata DEBIT (positive amount) for the on-credit portion. The sign
  /// matches the ledger CHECK constraint (debit > 0); outstanding stays a clean
  /// `Σ amount_paise` (CLAUDE.md §4-5).
  Future<void> _appendKhataDebit({
    required String customerId,
    required int amountPaise,
    required String saleId,
    required String date,
  }) {
    return _db.into(_db.ledgerEntries).insert(LedgerEntriesCompanion.insert(
          id: Ids.newId(),
          storeId: storeId,
          customerId: customerId,
          entryDate: date,
          type: LedgerEntryType.debit,
          amountPaise:
              amountPaise, // positive: increases what the customer owes
          sourceType: LedgerSource.sale,
          createdAt: nowIso(),
          sourceId: Value(saleId),
          staffId: Value(actor.staffId),
        ));
  }
}
